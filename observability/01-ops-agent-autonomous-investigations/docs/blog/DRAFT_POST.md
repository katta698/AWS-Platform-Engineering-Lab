# AWS Ops Agent in Practice: Cross-Account Incident Investigation, RCA and Human-Controlled Actions

> **Draft of the published article**, kept so the repo and the blog stay in step.
> Full report: [`LAB_REPORT.md`](../LAB_REPORT.md) · Rebuild it: [`IMPLEMENTATION_GUIDE.md`](../IMPLEMENTATION_GUIDE.md)

*An agent investigated a real incident across three AWS accounts in under five minutes and reached a root cause I can prove was correct. It never changed a single piece of infrastructure — and that turns out to be the more interesting half.*

| | |
|---|---|

  | **Question** | Can AWS Ops Agent investigate an incident across accounts, find the root cause and document it, while a human keeps control of every action? |
  | **Answer** | **Investigation: yes.** Fastest run 4m 46s unattended, reading three accounts, with a root cause I could verify line by line against the deployed source.**Remediation: not demonstrated.** The only action ever executed was a ServiceNow write, and it was human-approved. |
  | **Architecture** | Hub and spoke across three accounts. A CloudWatch alarm fires in the spoke; EventBridge invokes a bridge Lambda that posts to the agent space webhook in the hub; the agent assumes a read-only cross-account role to investigate, and a separate tag-gated role for approved actions. |
  | **AWS services** | CloudWatch (alarms, logs, metrics) · EventBridge · Lambda · SQS · DynamoDB · CloudTrail · IAM and STS · Organizations · AWS Ops Agent |
  | **Also integrated** | ServiceNow · Microsoft Teams · Datadog (registered, but not used by the agent — see below) |
  | **Cost** | $0.61 in deployment charges. **$20.39** of agent usage across five investigations and about ten chats combined — the two cannot be separated in Cost Explorer. |
  | **Not shown** | No infrastructure remediation was executed. Datadog was registered but never queried by the agent, so independent correlation was not demonstrated. Bidirectional Teams chat and organisation-scoped Omni both failed. |
  | **Scope** | Three accounts, one workload, two investigations. Nothing here validates enterprise-scale behaviour. |

## The problem this is trying to solve

At 02:14 an alarm fires. Someone wakes up and spends the next forty minutes on a mix of two things. Most of it is retrieval: open the alarm, find the failing component, switch to the account that owns it, read the logs, check whether anything changed recently, pull the metrics either side of the failure. Some of it is not. Deciding whether what you are looking at is a cause or a symptom is diagnosis, and that takes judgement.

The retrieval is mechanical and it dominates the clock. The engineer reaches the parts that need judgement tired, having spent most of their awake time fetching things.

That split is the argument for an operations agent — not "replace the engineer", but "do the fetching, and lay it out". The agent also proposes a diagnosis, and that proposal still needs checking, which is the distinction the rest of this article keeps returning to.

### Traditional versus agent-assisted

| Step | On-call today | With the agent |

| Notice | Paged by the alarm | Same alarm, routed to the agent as well |

| Gather evidence | Manual, per account, several consoles | Autonomous, cross-account, read-only |

| Correlate | Manual, by memory and browser tabs | Autonomous |

| Root cause | Manual | Proposed, with its evidence attached |

| Record it | Manual, often after the fact | Drafted; written on approval |

| **Decide and act** | **Human** | **Human** |

The bottom row does not move. That is the design — and in this lab it was also the limit.

Two of those rows are the agent's to own outright: gathering evidence and correlating it. Proposing a root cause is the agent's too, but the output is a *candidate* — it needs checking against the workload before anyone acts on it. Deciding and acting stay with the engineer.

**What was measured, and what was not.** The investigation durations here are real: 4m 46s and 11m 5s, taken from the agent's own journal timestamps. The engineering time that would have been saved is **not measured** — no human worked the same incident under timing, so there is no baseline to subtract from. Nothing in this lab supports a claim about MTTR, productivity, RCA accuracy across production incidents, or return on investment. Those need a controlled comparison, and that is a different experiment.

**When this is the wrong tool.** If the failure mode is known and the fix is deterministic — restart on OOM, scale on queue depth — write an SSM document or a Step Functions workflow. Those are cheaper, faster and testable. An agent earns its cost on the *unfamiliar* incident, where the expensive part is working out what happened.

## What AWS Ops Agent is, and what it is not

**A note on the name.** The console calls this **AWS Ops Agent**, and that is the name used throughout here. The API and IAM identifiers still carry the older one: the CloudTrail event source is `aidevops.amazonaws.com`, the managed policies are `AIDevOpsAgentActionsPolicy` and `AIDevOpsChannelAccessPolicy`, and the CloudFormation type is `AWS::AIDevOps::AgentSpace`. Those strings are reproduced verbatim below — if you search the docs for "Ops Agent" policies you will not find them.

It is a managed agent that you give an *agent space*: a scope containing the accounts it may read, the integrations it may call, and the approvals it must obtain. Incidents reach it through a webhook. It investigates, writes findings into a journal, and proposes actions it cannot take unaided.

It is not a monitoring product. It has no telemetry of its own. Everything it knows it reads from services you already run, which makes the distinction from the tools around it worth stating plainly.

|  | What it does | Role in this lab |

| **CloudWatch** | Collects and stores metrics, logs and alarms | The telemetry the agent read, and the alarm that started it |

| **CloudWatch Omni** | Natural-language querying over OpenTelemetry data | Deployed, largely empty — the workload was never instrumented |

| **Datadog** | Third-party observability | Registered as an MCP capability provider; not used by the agent |

| **Ops Agent** | Reads the above, reasons, proposes, asks permission | The subject of this lab |

**Datadog was registered here, and the agent never used it.** It was set up as an MCP capability provider and it answers when asked in chat. But across both investigation journals, every one of the 59 Datadog mentions is either CloudTrail noise from `DatadogAWSIntegration` polling AWS APIs — which the agent explicitly dismissed as unrelated to the failures — or a skill document describing the integration. It was never queried as a source of evidence.

That matters less than the second point. Datadog's AWS integration *forwards CloudWatch Logs and CloudTrail events into Datadog*. Had the agent queried both, it would have been reading one origin through two windows. Agreement between them would not have been corroboration. If you are buying a second observability platform expecting a second opinion during an incident, check how its data arrives first — an API-pull or forwarder integration gives you a second *view*, not a second *source*.

## Architecture

Conceptually this is six stages, and only the last one changes anything:

![Architecture - conceptual](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/main/observability/01-ops-agent-autonomous-investigations/docs/blog/architecture-conceptual.svg)

*Everything left of the human is read-only. That is a property of how the IAM roles were built, not a promise about the agent's behaviour.*

What was actually deployed: three accounts, two of which matter. A spoke carries the workload and two cross-account roles. A hub carries the agent space, the EventBridge rule and the bridge Lambda.

![Architecture - technical](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/main/observability/01-ops-agent-autonomous-investigations/docs/blog/architecture-technical.svg)

***1** the consumer fails and fills the dead-letter queue. **2** EventBridge matches the alarm. **3** a bridge Lambda reshapes it. **4** it posts to the webhook. **5** the agent assumes a read-only role in the spoke. **6** it writes to ServiceNow and Teams, on approval. The elevated role exists, is tag-gated, and was never used.*

The bridge Lambda is not an accident of the lab. There is no native EventBridge target for an agent space, so something must translate an alarm state change into the agent's incident schema. An EventBridge API Destination is the obvious alternative to evaluate — it would still need the webhook's bearer auth configured as a connection, an input transformer producing the exact payload shape, and its own delivery and retry validation. I did not test that path; a Lambda was easier to debug.

## The incident, end to end

**What was deployed.** A deliberately fragile workload: an SQS queue feeding a Lambda consumer, a DynamoDB table provisioned at 1 write capacity unit with no autoscaling, a dead-letter queue, and a CloudWatch alarm on DLQ depth.

**How it was broken.** Two faults at once. A load generator wrote concurrently to the undersized table, and a fault injector pushed five deliberately malformed messages into the queue. The consumer raises on malformed input, so those five failed, retried, and landed in the dead-letter queue.

Getting it to fail at all took three attempts. The first DynamoDB throttle test produced **zero throttles** — roughly 300 seconds of banked burst capacity absorbed everything. Real throttles needed larger items and genuine concurrency.

![CloudWatch alarm for the dead-letter queue in ALARM state with its metric graph](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/main/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/55-cloudwatch-alarm-dlq.png)

***Proves the trigger existed.** The DLQ alarm in ALARM state. This was the agent's only input — nobody described the problem to it.*

**How the investigation started.** The alarm reached EventBridge, the bridge Lambda reshaped it, and the agent opened an investigation on its own. The schema matters more than it should: omit `eventType`, `incidentId`, `action` or `priority` and the webhook returns **HTTP 200 and does nothing**. A success response that silently discards your event cost me an hour.

![Teams channel showing an investigation triggered automatically by a CloudWatch alarm](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/main/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/172-teams-auto-triggered.png)

***Proves nobody started it.** The investigation card arrives in Teams with no human in the loop: alarm, to investigation, to notification.*

### Timeline

Timestamps are from the agent's own investigation journal.

| Elapsed | What happened |

| 00:00 | Investigation opened from the alarm |

| ↓ | Reads CloudWatch Logs and metrics in the spoke account |

| ↓ | Reads CloudTrail for the failure window; dismisses Datadog's polling calls as unrelated |

| ↓ | Identifies 381 write throttles on the orders table |

| ↓ | Separates the two faults: capacity, and five malformed messages |

| **04:46** | Investigation complete — 114 journal records |

The first investigation, run the night before against a wider scope, took **11 minutes 5 seconds** and produced 133 records. Both are unattended wall-clock times from first to last journal entry. Neither is a benchmark: two runs, one workload.

![Agent investigation findings listing throttling, the fault injection burst and the malformed messages](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/main/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/23-investigation2-findings.png)

***Proves what it concluded.** Three findings and two symptoms, each carrying its own evidence. Note that it distinguished the *injected* burst from the capacity problem rather than blaming one for the other.*

![Agent mitigation plan listing proposed steps with blast radius](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/main/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/24-investigation2-mitigation.png)

***Proves it proposed rather than acted.** A mitigation plan with blast radius and rollback. None of it was executed.*

## Why the root cause was correct

Showing that an agent produced a root cause is easy. Showing it was *right* means checking its conclusions against the thing it investigated. Because the workload is in version control, every finding can be verified line by line.

| The agent concluded | Verified against |  |

| Table provisioned at 1 WCU with no autoscaling | `main.tf` — `write_capacity = 1`, `billing_mode = "PROVISIONED"`, and no autoscaling resource exists | Correct |

| Five malformed messages, dead-lettered by design | `inject_fault.py` — `for i in range(5)` sending `{"poison": true, "reason": "malformed-i"}` | Correct |

| The consumer always rejects them | `scanner.py` — `raise ValueError("unprocessable message: …")` | Correct |

| A Terraform visibility-timeout change preceded the failures | `main.tf` — `visibility_timeout_seconds = 90`, reduced from 360 | Correct |

| 381 write throttles | CloudWatch metrics for the window | Correct |

Two things stand out. It correctly identified the fault injection as *a test* rather than an organic failure. And it kept the two faults separate instead of collapsing them into one story — the throttling and the dead-lettered messages had different causes, and conflating them is exactly the mistake a tired human makes at 02:14.

The honest caveat: this is a small workload I wrote, with its source available. A real estate has more services, worse tagging and no such ground truth. **RCA accuracy on unfamiliar production incidents is unmeasured here** and would need a sampled review against human-written RCAs to establish.

## Cross-account access, approvals and attribution

This is the part I would examine first if I were evaluating the architecture, and the part most demonstrations skip.

### Two roles, not one

Each spoke account gets **two separate roles**: a read-only role for investigation, and an elevated role for approved actions. They are deployed by StackSet and trust `aidevops.amazonaws.com` with `sts:AssumeRole`, `sts:SetSourceIdentity` and `sts:TagSession`.

Both pin `aws:SourceAccount` and `aws:SourceArn` to the agent space ARN. That is the documented mitigation for the [confused deputy problem](https://docs.aws.amazon.com/IAM/latest/UserGuide/confused-deputy.html): without it, another customer's agent space could in principle ask the service to assume your role.

The elevated role deliberately does **not** use the managed `AIDevOpsAgentActionsPolicy`, which grants all actions on all resources. Its mutations are gated on a resource tag instead:

```
Action:
  - ec2:ModifyVolume
  - autoscaling:SetDesiredCapacity
  - lambda:PutFunctionConcurrency
  - dynamodb:UpdateTable
  - rds:ModifyDBInstance
Condition:
  StringEquals:
    aws:ResourceTag/ops-agent-managed: 'true'
```

Every mutation is tag-gated. How reversible each one is varies, and the policy does not encode that — `autoscaling:SetDesiredCapacity` can be set back, but `ec2:ModifyVolume` growing a volume cannot be undone by shrinking it. The action with no recovery at all, `sqs:PurgeQueue`, is gated twice: it is additionally restricted to queue names matching `*-dlq`, so the agent cannot purge a live queue even if the tag were applied. The role is a ceiling; approval and a per-action session policy narrow it further at execution time. Reading "tag-gated" as "safe to approve quickly" would be a mistake.

![Agent space showing its registered and associated capability providers](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/main/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/108-agentspace-capabilities.png)

***Proves what it was wired to.** Capability providers register at *account* level, and `RegisterService` is not `AssociateService` — a provider shows as "not connected" until both calls have run.*

### Every write needed a human

The agent did not create its ServiceNow incident autonomously. It *requested* each write and a person approved it — three separate approvals: create the incident, set its state, add the RCA work note.

![Approval card for the agent's update_servicenow_incident call](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/main/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/166-approval-card-onscreen.png)

***Proves the write was gated.** `update_servicenow_incident` waiting on a human, with its arguments shown before anything runs.*

![Approval card showing tool details, risk assessment, blast radius and rollback notes](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/main/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/168-approval-card-worknote.png)

***Proves what a reviewer sees.** Tool, risk, blast radius and rollback on one card. This is what an engineer reads at 08:30 before deciding.*

![ServiceNow incident showing the agent-written root cause analysis as a work note](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/main/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/33-servicenow-rca-work-note.png)

***Proves the record was written.** The RCA in the ticket. One flaw: the note is stamped `admin` — I never built a dedicated ServiceNow integration user, so on that side the agent is indistinguishable from a human.*

### What CloudTrail actually records

The approval appears in CloudTrail as `UpdateApprovalAction` against `aidevops.amazonaws.com`, carrying:

```
"userName": "AROA…-katta698"
"requestParameters": {
  "singleUse": true,
  "action": "APPROVED",
  "finalPattern": {
    "tool": "add_servicenow_incident_note",
    "argumentPins": { "sys_id": …, "thread": …, "note": … }
  }
}
```

`singleUse` with `argumentPins` means one call, one argument set, once. Approving "add this note to this ticket" does not grant "add notes to tickets". That is the correct design and it is rarer than it should be.

![CloudTrail event showing the named source identity on the approved action](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/main/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/31-cloudtrail-approval-attribution.png)

***Proves who approved.** A source identity, not just a role ARN. This requires `sts:SetSourceIdentity` alongside `sts:AssumeRole` — omit it and the trail shows a role, and the audit story collapses.*

**What this does not prove.** CloudTrail attributed the *approval*. It did not attribute an action against AWS infrastructure, because no such action ever ran. Whether a directed `dynamodb:UpdateTable` would carry the approver's source identity through to the target account's CloudTrail is **untested here**, and it is the first thing I would verify before relying on this for audit.

## What was proven, and what was not

![Architecture - lifecycle](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/main/observability/01-ops-agent-autonomous-investigations/docs/blog/architecture-lifecycle.svg)

*The left half ran with no human. The right half ran only with one. The red box did not run at all.*

| Capability | Status | Evidence |

| Alarm → investigation, no human | Demonstrated | Journal, Teams card |

| Cross-account reads | Demonstrated | Three accounts in one transcript |

| Correct root cause | Demonstrated | Verified against source |

| Incident record and RCA | Demonstrated, human-approved | CloudTrail, ServiceNow |

| Approval and attribution | Demonstrated for the approval itself | CloudTrail event |

| Teams delivery | Demonstrated | Channel cards |

| CloudWatch Omni | Partial — account scope only, mostly empty | No OTel instrumentation |

| Datadog as a second source | **Not demonstrated** | Never queried; not independent anyway |

| Infrastructure remediation | **Not attempted** | Role deployed, never exercised |

| Bidirectional Teams chat | **Failed** | Required managed policy does not exist |

| Organisation-scoped Omni | **Failed** | Silent failure; account scope works |

| Enterprise scale | **Untested** | Three accounts, one workload |

### The two failures worth knowing about

Bidirectional Teams chat needs an IAM role built on `AIDevOpsChannelAccessPolicy`. That managed policy does not exist — role creation fails with `NoSuchEntity`. The console names the policy while being unable to attach it.

![Agent space Teams association form naming the AIDevOpsChannelAccessPolicy managed policy](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/main/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/124-teams-bidirectional-on.png)

***Proves the dead end.** "Creates the role in your account with the `AIDevOpsChannelAccessPolicy` AWS managed policy attached." That policy is not in IAM.*

Separately, three organisation-scoped `observabilityadmin` operations failed without a usable error while their account-scoped equivalents worked first time.

**Both are my observations, not confirmed AWS defects.** I wrote them up but never filed a support case, so no AWS engineer has reproduced or acknowledged either. Treat them as "this did not work for me, and here is exactly what I ran". The write-up is in the repository.

## Cost, and what it would mean at scale

| Item | Measured |

| Deploy day — hub, spoke, workload, StackSet, every integration | **$0.61** |

| Agent usage — five investigations plus about ten chat sessions | **$20.39** |

| Everything else (EC2, EBS, logs, S3, DynamoDB) | $0.61 |

| Credits applied | $0 |

**Deployment charges were negligible here; agent usage was not.** The day the entire estate went in came to $0.61, below the pre-existing daily baseline. That reflects this lab's shape — a handful of small resources running for days rather than months. An estate with real telemetry volumes pays for CloudWatch ingestion and retention whether or not an agent ever reads it.

The tempting arithmetic is $20.39 over five investigations, about $4 each. **That number is wrong** — the $20.39 also covers roughly ten chat sessions, and Cost Explorer does not separate agent investigations from agent chats. What can honestly be said is that twenty dollars bought about fifteen agent interactions of mixed kinds. A real per-investigation figure needs a controlled run that performs investigations only, which is a straightforward experiment and one I did not do.

**Cost Explorer takes roughly 24 hours to settle.** One day read **$12.71** six hours in and settled at **$16.65** — investigations run late in the local evening landed on the following UTC day. I reported this lab's cost twice and was wrong both times. A budget alert at 80% of $30 surfaced the real number, not my own checking.

In this lab agent usage dominated the bill by roughly thirty to one. Whether that ratio holds across hundreds of accounts is untested — at real telemetry volumes, CloudWatch ingestion and retention may well be the larger line. What does carry over is the *shape* of the agent charge: it is per-investigation, so it scales with how often you let one start. That reframes the design problem. You do not ask "can it investigate?" — you ask **"what is allowed to open an investigation?"** An over-broad EventBridge pattern becomes a cost incident, not merely a noisy one. I learned that in miniature: my first rule matched *every* alarm in the hub account, including three unrelated production alarms.

**Nothing in this lab validates enterprise-scale behaviour.** Three accounts and two investigations say nothing about concurrency limits, API throttling, or what happens when two hundred alarms fire during a regional event.

## Production readiness gaps

Taking this past a lab, in the order I would fix them.

**Mandatory.**

- **Duplicate suppression.** Nothing stops a flapping alarm opening an investigation per transition. With per-investigation billing that is both a noise defect and a cost defect. No idempotency key was implemented.
- **Alarm filtering by severity.** Decide deliberately which severities justify an autonomous investigation.
- **Webhook secret in Secrets Manager.** Mine was a Lambda environment variable, which is how it ended up in a screenshot.
- **EventBridge DLQ and retry policy on the bridge.** Not configured — a failed invoke is lost silently.
- **Scope the agent's knowledge.** Its skill index listed unrelated personal projects. It had no reason to see them, and untrusted content reaching a reasoning agent is a prompt-injection surface.
- **Per-account cost controls.**

**Worth doing, untestable here.** Post-remediation health validation, rollback automation and recommendation validation all presuppose a remediation step this lab never reached.

## What you should take away

If you are considering this for your own estate, nine things from this lab are worth carrying over. They are ordered by how much trouble they save.

- **Start read-only.** Autonomous investigation is the part that worked and the part with no blast radius. Prove it on your own incidents before wiring anything that can execute.
- **Separate the investigation role from the execution role.** Two roles per account, not one. The read-only role does the work; the elevated role sits unused until an approval unlocks it.
- **Filter, qualify and deduplicate alarms before they can start anything.** Investigations bill per run and nothing here suppressed a flapping alarm. My first EventBridge rule matched every alarm in the account, including three unrelated production ones.
- **Validate the RCA against the workload, not against plausibility.** The agent's findings read well even when they are wrong. I could check these because I wrote the workload; in a real estate you need a deliberate way to confirm.
- **Check that a registered integration is actually being used.** Datadog was registered, associated and reachable, and the agent did not consult it once during either investigation. Registration is not usage.
- **Know whether your second platform is a second source or a second window.** A forwarder or API-pull integration gives you another view of the same origin. Agreement between the two is not corroboration.
- **Use deterministic automation for known failure modes.** If you can write the runbook, write an SSM document instead. It is cheaper, faster and testable. The agent earns its cost on the unfamiliar incident.
- **Validate approval, execution, attribution and recovery as four separate things.** This lab proved approval and attribution for a SaaS call and nothing about the other three.
- **Measure cost per investigation before you scale it.** One controlled run that only performs investigations gives you the number. I did not do it, and so I do not have it.

### And five things I got wrong

- **Read the API shape before the documentation.** Three dead ends — the Datadog MCP path, Teams registration, the webhook schema — were each resolved in minutes by inspecting the model. Where the two disagreed, the API was right every time.
- **Test the account-scoped path before calling an org-scoped blocker fatal.** I declared Omni impossible twice; account scope worked first try.
- **Design the measurement before running the experiment.** The cost-per-investigation number does not exist because I never ran investigations in isolation. One controlled run would have produced it.
- **Be suspicious of your own best result.** The Datadog correlation claim was the most impressive thing in the first draft and the only one that did not survive checking.
- **Never run teardown with `--yes` until the scope is unambiguous.** I destroyed the agent space, five investigations and the whole workload while scenarios were still untested.

The part that works is better than I expected. An alarm really can wake an agent that reads across account boundaries and reaches a conclusion a human can check and agree with, in under five minutes, at two in the morning.

The part that does not work is more interesting. The approval gate is well designed — single-use, argument-pinned, attributed to a named human — and in this entire lab it was never once used to change a piece of infrastructure. What was demonstrated is the gate in front of a *SaaS* call: a ServiceNow write, approved and attributed. Executing an AWS infrastructure action through it, and whether the approver's identity survives into the target account's CloudTrail, are both untested. The gate looks sound; it is not yet proven in the case that matters most. If you are evaluating an operations agent, that gap is the first question to ask, and the demos will not answer it for you.

## Repository and references

The [implementation repository](https://github.com/katta698/AWS-Platform-Engineering-Lab/tree/main/observability/01-ops-agent-autonomous-investigations) holds the Terraform, both Lambdas, the StackSet roles, the fault injector, the full lab report, all 41 redacted screenshots, a 64-issue troubleshooting log and the write-up of the two unfiled defects. Account IDs, organisation IDs, agent space identifiers and the operator's IP address are masked throughout.

- [Monitoring and controlling actions taken with assumed roles](https://docs.aws.amazon.com/IAM/latest/UserGuide/id_credentials_temp_control-access_monitor.html) — `sts:SetSourceIdentity`, which the attribution story depends on
- [The confused deputy problem](https://docs.aws.amazon.com/IAM/latest/UserGuide/confused-deputy.html) — `aws:SourceAccount` and `aws:SourceArn` on the spoke trust policies
- [Amazon CloudWatch pricing](https://aws.amazon.com/cloudwatch/pricing/) — the Omni billing dimensions and what the OpenTelemetry ingestion credit covers
