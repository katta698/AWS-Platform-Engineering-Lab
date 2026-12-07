# Observability Series #1 — The agent opened its own investigation, correlated two vendors and wrote the RCA; the one thing it never did was fix anything

> **Draft, not published.** This is the blog post for review. The full lab report is in [`LAB_REPORT.md`](../LAB_REPORT.md).

*A three-account lab, 147 screenshots, 64 logged failures and roughly $21 — and an honest account of the third of it that did not work.*

## The Claim

I wanted one falsifiable thing: **at 02:14, with nobody awake, can an alarm cause an agent to investigate across accounts, reach a correct conclusion, record it where the on-call engineer will find it, and then change something only with a named human's consent?**

Most of that is true. One part of it is not, and it is the part every vendor slide implies. The agent never fixed anything. The only action it ever executed was *writing to a ticket*.

That distinction is the whole post. Everything below is evidenced, including the failures.

## Verdict

  - ✅ Autonomous investigation from an alarm
  - ✅ Cross-account reads, no per-account login
  - ✅ Datadog ↔ CloudWatch correlation
  - ✅ Agent-created ServiceNow incident + RCA
  - ✅ Approval gate with CloudTrail attribution
  - ✅ Teams delivery to the on-call channel
  - 🟡 CloudWatch Omni — account scope only
  - ❌ Infrastructure remediation executed
  - ❌ Bidirectional Teams chat

**Read the verdict strip as the summary.** Six capabilities proved out, one proved out only at account scope, and two did not work at all — one of which is an AWS-side bug nobody can currently work around.

## 02:14 — What Actually Happened

A Lambda in a spoke account starts failing. Messages pile into a dead-letter queue. A CloudWatch alarm fires.

Here is the first thing worth knowing, because it is not in any quickstart: **a CloudWatch alarm cannot reach an agent space on its own.** There is no native target for it. The alarm goes to EventBridge, EventBridge invokes a small bridge Lambda, and that Lambda reshapes the alarm into the agent's incident schema and POSTs it to the space webhook.

The schema matters more than it should. Miss `eventType`, `incidentId`, `action` or `priority` and the webhook returns **HTTP 200 and does nothing** — the response body explains why, very quietly. I lost an hour to a successful request that created no investigation.

![The Ops Agent console showing the required webhook data schema with eventType, incidentId, action and priority fields](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/11-opsagent-add-webhook-dialog.png)

***The schema, stated plainly by the console.** `eventType`, `incidentId`, `action`, `priority`. Miss one and you get HTTP 200 and silence.*

![Teams channel showing an investigation that was triggered automatically by a CloudWatch alarm, with no human involvement](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/172-teams-auto-triggered.png)

***No human in this loop.** The alarm fired, the bridge Lambda posted, the agent opened its own investigation and the card arrived in Teams. This is the claim, working.*

Getting the fault to happen at all was its own lesson. My first DynamoDB throttle test produced **zero throttles** — roughly 300 seconds of banked burst capacity quietly absorbed everything I threw at it. Real throttles needed larger items and genuine concurrency.

![CloudWatch alarm for the dead-letter queue in ALARM state with its metric graph](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/55-cloudwatch-alarm-dlq.png)

***The alarm that starts everything.** Getting the fault to fire at all took work: a first DynamoDB throttle test produced zero throttles because roughly 300 seconds of banked burst capacity absorbed it.*

## Architecture

![Architecture](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/architecture.svg)

***1–5** the trigger path: a failing function fills the dead-letter queue, the alarm fires, and a bridge Lambda turns it into an incident the agent will accept. **6** the agent reads two independent sources and cross-checks them. **7** it writes the incident and the RCA itself. **8–9** a directed action runs only after a named human approves it, and CloudTrail records that person rather than a role. **Step 7 is the only one that ever executed against anything outside AWS, and no step ever changed infrastructure.***

Three accounts: a hub holding the agent space, and two spokes carrying the workload and the IAM roles the agent assumes. The roles are the load-bearing part. `sts:AssumeRole` alone is not enough — omit `sts:SetSourceIdentity` and attribution dies silently, which defeats the entire point of the approval gate.

![The agent space overview showing its registered and associated capabilities](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/108-agentspace-capabilities.png)

***The agent space and what it is wired to.** Capability providers are registered at *account* level, not space level, and `RegisterService` is not `AssociateService` — a provider stays *not connected* until both calls have run.*

## What Worked

### It genuinely reads across accounts

No per-account console login, no credential juggling. The agent assumed its spoke role, read logs, metrics, tags and CloudTrail, and arrived at a correct cause. It did this while **missing `lambda:GetFunction`** from its own access policy — it worked around the gap and still reached the right conclusion, which I found more impressive than if the permission had been there.

![Agent investigation findings listing the root cause of the Lambda failures](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/23-investigation2-findings.png)

***The findings.** Correct cause, identified from telemetry the agent gathered itself across account boundaries.*

![Agent mitigation plan with proposed steps and blast radius](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/24-investigation2-mitigation.png)

***And the mitigation plan.** Proposed, scoped, with a blast radius — but, crucially, not executed. See the next section.*

### Two vendors, one answer

This was the result I least expected to work cleanly. Datadog is registered as an MCP capability provider, so the agent can query it as a tool and cross-check it against CloudWatch. **The numbers cross-validated exactly.**

The registration itself has a trap in it: `RegisterService` is not `AssociateService`. Register the provider and it sits there showing *not connected* indefinitely, with nothing to indicate you are one call short.

![Datadog AWS integration page showing the account connected and installed](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/50-datadog-aws-integration.png)

***Datadog, connected to AWS** — and separately to Azure and GCP, which is why this series is not AWS-only. The agent reaches it as an MCP capability provider.*

![Side-by-side correlation of Datadog and CloudWatch metrics for the same incident window](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/39-datadog-cloudwatch-correlation-final.png)

***Two independent sources agreeing.** This is what makes an agent conclusion trustworthy rather than plausible — and it is the single most valuable thing in the lab.*

[Datadog setup, monitors and the cross-cloud integrations in the full report →](https://github.com/katta698/AWS-Platform-Engineering-Lab/blob/main/observability/01-ops-agent-autonomous-investigations/docs/LAB_REPORT.md)

### It opens its own ticket

Not "a Lambda opens a ticket on the agent's behalf." The agent called ServiceNow itself, created the incident, wrote the description, set the priority, moved the state and added the RCA as a work note — under three separate approvals.

![Approval card for the agent's update_servicenow_incident call, showing tool details and Approve and Deny buttons](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/166-approval-card-onscreen.png)

***The agent asking to touch ServiceNow.** `update_servicenow_incident`, with the exact arguments pinned, waiting on a human. Approving this does not grant the next one.*

![ServiceNow incident showing the agent-written root cause analysis as a work note](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/33-servicenow-rca-work-note.png)

***The RCA, written into the ticket.** One flaw: the work note is stamped `admin`, indistinguishable from a human's. AWS-side attribution is perfect; ServiceNow-side is absent because I never built a dedicated integration user.*

[Every ServiceNow step, including the OAuth configuration, in the full report →](https://github.com/katta698/AWS-Platform-Engineering-Lab/blob/main/observability/01-ops-agent-autonomous-investigations/docs/LAB_REPORT.md)

### The approval gate is the best-designed part

An approval is `singleUse: true` with `argumentPins`: **one call, one argument set, once.** Approving "restart the service" does not grant "restart any service" — the arguments are pinned at approval time. That is the correct design, and it is rarer than it should be.

![Approval card showing tool details, risk assessment, blast radius and rollback notes with Approve and Deny buttons](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/168-approval-card-worknote.png)

***Tool, risk, blast radius, rollback — on one card.** `singleUse: true` with `argumentPins`: one call, one argument set, once.*

![CloudTrail event showing the named human source identity on the approved action](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/31-cloudtrail-approval-attribution.png)

***CloudTrail names the human.** Not the agent, not a service role — the person who approved. This requires `sts:SetSourceIdentity` alongside `sts:AssumeRole`; without it the trail shows a role and the audit story collapses.*

### Teams, eventually

Teams took the longest of anything here and almost none of it was technical. My personal Microsoft account has no tenant, so it could not be used. The tenant I did have held zero licences, and the admin centre's purchase flow failed repeatedly — the **public signup page worked**, into the same tenant, with no rework of the consent I had already granted.

Then: two consent gates, not one. An Entra admin grant, *and* a separate Authorize card inside the channel itself.

![The AWS DevOps Agent authorization request card inside the Teams channel with Authorize and Deny buttons](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/144-teams-channel-awsops.png)

***The second consent gate.** Tenant-level admin consent is not channel-level consent. Expect two per SaaS integration and request both up front.*

### CloudWatch Omni, at account scope

Omni answers questions in natural language over existing CloudWatch data and generates PromQL to do it. Reading data already in CloudWatch through the dataset integration is **not ingestion**, so it is free — and UI queries are free too.

![CloudWatch Omni answering a natural-language question with generated PromQL over real metrics](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/101-omni-promql-answer.png)

***Natural language in, PromQL out, real metrics underneath.** The "has this happened before?" question, answered without writing a query.*

[The whole Omni walkthrough, domain and space setup included, in the full report →](https://github.com/katta698/AWS-Platform-Engineering-Lab/blob/main/observability/01-ops-agent-autonomous-investigations/docs/LAB_REPORT.md)

![CloudWatch Omni application map showing no services to display](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/95-omni-application-map.png)

***And this is Omni without OpenTelemetry.** "No services to display." The service map, traces and most dashboards stay empty until something is instrumented — the single biggest caveat on the product.*

## What Didn't Work, and Why

**This section exists because a lab writeup that only shows the wins is marketing.** Roughly a third of what I set out to prove did not work, and two of the failures are AWS-side defects rather than mistakes of mine.

### Nothing was ever remediated — the headline gap

No DLQ purge. No capacity change. No SSM document. The approval mechanism works and is well designed, but the only action that ever ran through it was *writing to a ticket*. I proved the gate; I did not prove it can fix infrastructure.

Stated plainly: **if a slide built on this lab says "auto-remediation", that is currently unsupported.** One SSM document executed under approval would convert this from monitoring into operations, and it is the first thing I will do next.

### Organization scope silently fails; account scope works first try

Three separate things failed the same way — the centralization rule, `StartTelemetryEvaluationForOrganization`, and the Omni org-level space. All three are organization-scoped `observabilityadmin` operations. All three failed without a usable error. The account-scoped equivalents worked on the first call.

![Omni space creation failing with a not-a-member error for an account that is demonstrably a member of the organization](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/77-omni-space-error-details.png)

***"Not a member" — for an account that is demonstrably a member.** Verified against `list-accounts`. This is written up as a support case in the repo.*

I called this unfixable twice. I was wrong both times, and the lesson is worth more than the finding: **test the account-level path before declaring an org-level blocker fatal.**

### Bidirectional Teams chat is impossible right now

Replying to the agent from inside Teams needs an IAM role built on `AIDevOpsChannelAccessPolicy`. **That policy does not exist.** Creating the role fails with `NoSuchEntity`. This is not a permissions problem or a misreading of the docs — the managed policy the documentation requires is absent, so the capability cannot be configured today.

![The agent space Teams association form with bidirectional mode enabled, naming the AIDevOpsChannelAccessPolicy managed policy](https://raw.githubusercontent.com/katta698/AWS-Platform-Engineering-Lab/observability-01-ops-agent/observability/01-ops-agent-autonomous-investigations/docs/blog/screenshots/124-teams-bidirectional-on.png)

***The console names the policy it cannot attach.** “Creates the role in your account with the `AIDevOpsChannelAccessPolicy` AWS managed policy attached.” That policy does not exist. The toggle is here, the role is impossible.*

### Everything else I did not get to

- **ServiceNow- and Datadog-initiated triggering.** Both webhooks exist and were never fired. A ServiceNow Business Rule posting to its webhook is the last piece of the incident-driven story.
- **Systems Manager remediation.** Never tested at all.
- **OpenTelemetry instrumentation.** Without it there are no traces, no service map, and most of Omni stays empty.
- **Programmatic approval.** Returns "response was malformed"; I had to approve through the operator web app. Unresolved.

## Issues and Resolutions

64 logged in full in the repo. These are the ones that will cost someone else a day.

  
**1.  Terraform plan is never clean**

  
    
Repeated applies kept showing drift on resources nobody had touched.

    
**Resolution** - `awscc` returns server-side defaults for `skill_type`, `status` and `tools`. Declare them explicitly and the plan settles.

  

  
**2.  HTTP 200, and nothing happens**

  
    
The webhook accepted every POST and created no investigation. A success response is the worst possible failure mode.

    
**Resolution** - Wrong payload schema. `eventType`, `incidentId`, `action` and `priority` are all required. The response body says so, quietly, and nothing else surfaces it.

  

  
**3.  A signing secret ended up in a screenshot**

  
    
My redaction pipeline covered account IDs and GUIDs. It did not cover a base64 webhook signing secret or a 32-hex Datadog External ID, and both were photographed before I noticed.

    
**Resolution** - Three screenshots quarantined, patterns added for base64 runs and 32-hex strings, and a rule for next time: **capture secret-bearing screens last, or not at all.**

  

  
**4.  The account ID survived redaction on every wide capture**

  
    
Text-replacement redaction worked everywhere except the console's own account menu, which kept leaking the ID on every full-width screenshot.

    
**Resolution** - The AWS console renders it inside a **closed shadow root**, which no injected script can reach. Covered with an overlay element positioned over the region instead.

  

  
**5.  An approval that could not be approved**

  
    
Chats created through the API were invisible in the operator web app, so the approval card they generated could never be actioned.

    
**Resolution** - API-created chats need a `userId`. Without one the chat exists, the approval exists, and no human can ever see it.

  

  
**6.  SQS event source mapping rejected**

  
    
`CreateEventSourceMapping` failed with nothing obviously wrong in the configuration.

    
**Resolution** - The queue's visibility timeout must be **greater than or equal to the Lambda timeout**. Raise the queue, not the function.

  

**The pattern across all 64:** three dead ends — the Datadog MCP path, the Teams registration flow and the webhook schema — were each resolved in minutes by inspecting the API shape rather than reading the documentation. Where the two disagreed, the API was right every time.

## What It Cost

| | |
|---|---|

  | Deploy day | $0.61 |
  | Per investigation | ≈ $4 |
  | Agent total | $20.39 |
  | Everything else | $0.61 |
  | Credits applied | $0 |

**Deploying cost nothing. Running the agent cost everything.** The day the entire hub-and-spoke, workload, StackSet and every integration went in came to $0.61 — *below* the pre-existing daily baseline. The cost arrived the next day, when investigations started: five investigations and roughly ten chats, $20.39, about $4 each.

**A lesson about Cost Explorer that I learned the hard way.** I reported these figures twice during the lab and was wrong both times. One day read **$12.71** six hours in and settled at **$16.65**; investigations run late in the local evening landed on the following UTC day and only appeared later. **Cost Explorer takes roughly 24 hours to settle — treat any same-day figure as a floor, not a total.** A budget alert at 80% of $30 is what finally surfaced the real number, not my own checking.

One more trap worth naming: the **CloudWatch Omni promotional credit does not apply to a lab like this.** It offsets OpenTelemetry *ingestion* only. Storage, queries and centralization copies are not covered, and reading existing CloudWatch data through the dataset integration is not ingestion. This lab ingested zero OTel, so the credit had nothing to offset — and I briefly mistook it for a charge, which is its own kind of alarming.

## At 500 Accounts and 8,000 Instances

The lab ran three accounts. The estate I actually care about is 500+ accounts and close to 8,000 EC2 instances, so the only number that matters is the one that scales: **roughly $4 per investigation.**

Nothing else here is usage-priced in a way that bites. Deployment is effectively free, Omni UI queries are free, and the first centralization copy is free. The agent is the meter.

That reframes the design problem entirely. At this scale you do not ask "can the agent investigate?" — you ask **"what is allowed to open an investigation?"** An EventBridge rule scoped too broadly is now a cost incident, not merely a noisy one. I learned that in miniature: my first rule matched *every* alarm in the hub account, including three unrelated production alarms that had nothing to do with the lab. At 8,000 instances that mistake has a very different invoice attached.

So the honest architectural conclusion is that the gating matters more than the agent. Alarm hygiene, tight event patterns, and a deliberate policy about which severities justify $4 of autonomous investigation.

## What I'd Do Differently

- **Read the API shape before the documentation.** Where they disagreed, the API was correct every time.
- **Test the account-scoped path before calling an org-scoped blocker fatal.** I declared Omni impossible twice; the account-level route worked on the first attempt.
- **Treat an API change and a portal change identically for evidence.** I split them, and a dozen changes had text logs and no screenshot until the very end.
- **Choose "open an investigation" over "answer in chat"** whenever anything needs to reach Teams, ServiceNow or the backlog. Chat leaves no trace outside the app.
- **Expect two consent gates per SaaS integration**, and request both up front.
- **Never run teardown with `--yes` until the scope is unambiguous.** I destroyed an agent space, five investigations, the topology and the whole workload while there were still scenarios left to test. The interrupt arrived after Terraform had already started.

## Closing Thought

The part of this that works is better than I expected. An alarm really can wake an agent that reads across account boundaries, cross-checks two independent telemetry vendors, reaches a correct conclusion, and records it where a human will find it at 08:30 — with the RCA already written.

And the part that does not work is more interesting than the part that does. The approval gate is excellently designed — single-use, argument-pinned, attributed to a named human in CloudTrail — and in this entire lab it was never once used to change a piece of infrastructure. The gate is production-ready. The thing behind the gate is not yet proven.

That gap is where the real engineering is, and anyone evaluating an operations agent should ask about it first.

*The full lab report, all 147 screenshots, the 64-issue troubleshooting log, the Terraform, the bridge Lambda and the support-case writeup are in the [repo](https://github.com/katta698/AWS-Platform-Engineering-Lab/tree/main/observability/01-ops-agent-autonomous-investigations). Account IDs are masked throughout.*

## Official AWS Reference

- [Amazon CloudWatch pricing](https://aws.amazon.com/cloudwatch/pricing/) — the Omni billing dimensions and what the OpenTelemetry ingestion credit covers
- [Monitoring and controlling actions taken with assumed roles](https://docs.aws.amazon.com/IAM/latest/UserGuide/id_credentials_temp_control-access_monitor.html) — `sts:SetSourceIdentity`, which the whole attribution story depends on
- [The confused deputy problem](https://docs.aws.amazon.com/IAM/latest/UserGuide/confused-deputy.html) — `aws:SourceAccount` and `aws:SourceArn` on the spoke trust policies
