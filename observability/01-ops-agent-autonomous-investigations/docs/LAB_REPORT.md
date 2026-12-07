# AWS Ops Agent · Datadog · ServiceNow · Teams · CloudWatch Omni
## A working lab, and an honest account of building it

Run 2026-12-05 → 2026-12-06. Three-account AWS Organization, `us-east-1`.

Account IDs, tenant GUIDs, API keys and the ServiceNow instance name are masked
in the browser before each screenshot is taken. Nothing here is publishable-sensitive.

---

## 1. What this set out to prove

One claim:

> **An alarm can reach an AI agent on its own. The agent investigates across
> accounts and across two telemetry vendors, raises its own ticket, writes up
> what it found, and stops before changing anything — and the human who
> authorises the change is named in CloudTrail.**

Not "the agent fixes things". The interesting question was never whether it can
act. It was whether you can tell afterwards who let it.

---

## 2. The scenario

**02:14.** Nobody is awake.

1. A Lambda starts failing; messages pile into a dead-letter queue
2. A CloudWatch alarm fires → EventBridge → a bridge Lambda → the agent's webhook
3. **The agent opens an investigation by itself**
4. It reads logs, metrics, tags and CloudTrail across accounts — no per-account login
5. It queries **Datadog** as well, and cross-checks the two
6. It **creates the ServiceNow incident**, writes the description and priority
7. It posts findings and a mitigation plan into the **Teams** on-call channel
8. **08:30** — an engineer reads the card. The RCA is already done
9. They review the approval card — tool, blast radius, rollback — and approve
10. The action runs. **CloudTrail names them.** The ticket updates
11. Later, someone asks **Omni** "has this happened before?" and saves the chart

Every step below is evidenced.

---

## 3. Architecture

```
          ┌──────────── management account (hub) ────────────┐
          │  Agent space  Prod-Ops-Space                      │
          │  capability providers: ServiceNow · Datadog · Teams│
          │  EventBridge → ops-agent-alarm-bridge → webhook    │
          └───────────────┬──────────────────┬────────────────┘
               assume role│                  │assume role
          ┌───────────────▼──────┐   ┌───────▼──────────────┐
          │ dev sandbox          │   │ DR target            │
          │ the PoC workload     │   │                      │
          └──────────────────────┘   └──────────────────────┘

   Datadog  ← AWS (3 accounts) + Azure + GCP, agentless, role delegation
```

| Component | Where | Notes |
|---|---|---|
| Agent space `Prod-Ops-Space` | hub | 25 Terraform resources, `awscc` provider |
| Spoke IAM roles | 2 spokes | CloudFormation StackSet on `Workloads-OU` |
| Associations | 3 AWS + ServiceNow + Datadog + Teams | all `valid` |
| Workload under test | dev sandbox | Lambda · SQS + DLQ · DynamoDB · S3 · EC2 · 1 alarm |

### Why a role in every account

Centralization moves *telemetry*. It does **not** grant *authority*. Reading a
spoke's EC2 inventory still means assuming a role there. The StackSet puts that
role in every account identically, so onboarding an account is "move it into the
OU".

Confused-deputy protection uses `aws:SourceAccount` + `aws:SourceArn`. Three STS
actions are required and all three are easy to miss: `sts:AssumeRole`,
`sts:SetSourceIdentity`, `sts:TagSession`. **Drop `SetSourceIdentity` and the
operator's name never reaches CloudTrail** — which would make the central claim
of this lab unprovable.

![Terraform apply](blog/screenshots/00-terraform-apply.png)
*25 resources. Agent space, IAM, skills, triggers, EventBridge, Transaction Search.*

![Agent space](blog/screenshots/03-opsagent-space-detail.png)
*`Prod-Ops-Space`. Topology is built by the agent as it works — 784 relationships
mapped by the end of the lab, with nobody drawing a diagram.*

---

## 4. Telemetry into Datadog

This layer existed before the agent. Datadog pulls from all three clouds;
nothing is pushed by a host agent.

![Datadog AWS integration](blog/screenshots/50-datadog-aws-integration.png)
*Three AWS accounts via **role delegation** — Datadog assumes
`DatadogIntegrationRole`, guarded by an External ID. That ID is masked here; the
first capture of this page leaked it in plaintext before the redaction patterns
were tightened.*

![Azure](blog/screenshots/48-datadog-azure-integration.png)
![GCP](blog/screenshots/49-datadog-gcp-integration.png)
*Azure via an Entra app registration. GCP via service-account impersonation —
that one needed an org-policy exception, because `iam.allowedPolicyMemberDomains`
blocks third-party principals org-wide by default.*

![Datadog hosts](blog/screenshots/61-datadog-infrastructure.png)
*One host, and it arrived **through the AWS integration**, not an installed
agent. No agent means no memory metrics, no disk, no process list.*

![Datadog monitors](blog/screenshots/62-datadog-monitors.png)
***12 monitors. 11 No Data, 1 Alert. None specific to the workload.** This is
what a default install looks like — twelve monitors, and not one would have
caught the actual incident.*

---

## 5. The agent control plane

![Capability providers](blog/screenshots/59-opsagent-capability-providers.png)
*The catalogue, tagged by role: **Telemetry** (Datadog, Dynatrace, Grafana,
Splunk), **Communication** (ServiceNow, Teams, Slack, PagerDuty), **Pipeline**
(GitHub, GitLab), **MCP Server**. Datadog and ServiceNow registered.*

**One agent, not many.** The structure is:

```
Agent space            ← the boundary: accounts, capabilities, approvals
  ├── Skills           reusable instructions
  ├── Custom agents    named personas, e.g. finops-auditor  ← the "FinOps agent"
  ├── Triggers         schedules
  └── Sub-agents       spawned automatically at runtime, never configured
```

A "FinOps agent" is a **configuration**, not a product. Ours is
`name = "finops-auditor"` in Terraform. And the agent fans out on its own — one
run showed *"77 tools · 3 agents used"* with sub-agents it named itself.

### The webhook — how anything wakes the agent

![Webhook dialog](blog/screenshots/11-opsagent-add-webhook-dialog.png)
![Auth options](blog/screenshots/12-opsagent-webhook-auth-step.png)
*A webhook is simply a URL the agent exposes:
`https://event-ai.us-east-1.api.aws/webhook/generic/<id>`. It's an AWS endpoint,
reachable from the internet so that ServiceNow and Datadog can call it too.*

**Direction decides the mechanism:**

| | How |
|---|---|
| Agent → system (write a ticket, post to Teams) | OAuth / stored credentials |
| System → agent (wake it up) | **always a webhook** |

Teams has no webhook — the agent only posts *to* it. The AWS accounts have none —
the agent assumes a role and calls the APIs directly.

**Three screenshots from the webhook flow are withheld.** The credential screen
shows the signing secret in plaintext, once. They sit in `_unredacted/`.

---

## 6. ServiceNow

> **Evidence gap.** The two captures intended for this section (`20-servicenow-oauth-entity-configured`, `21-servicenow-oauth-property`) both
> caught a logged-out login screen rather than the configured OAuth entity and
> system property. They prove nothing and have been removed rather than shown.
> The OAuth configuration itself is evidenced downstream: the agent could not
> have created `INC0010002` or written its work note without it.

Three things must all be true, and **no single page of documentation lists them
together**:

1. system property `glide.oauth.inbound.client.credential.grant_type.enabled` = `true`
2. the OAuth entity's `inbound_grant_type` = `client_credential`
3. the entity has a **bound user**

> **Evidence gap.** The capture for the P2 incident caught the same logged-out
> login screen as `20-` and `21-` (all three are byte-identical). The incident
> itself is evidenced by `166-approval-card-onscreen` and
> `33-servicenow-rca-work-note`.
*`INC0010001` at P2 — raised by hand, as the starting point.*

---

## 7. The workload and the faults

Four reversible faults, from `scripts/inject_fault.py`:

| Fault | Mechanism | Result |
|---|---|---|
| Latency | 10 concurrent deep scans | 10/10 × 200, duration spread |
| DLQ | 5 poison messages, `maxReceiveCount=2` | 5 in the DLQ |
| Throttle | 8 threads × ~8 KB for 90 s | 93 writes, 28 throttled |
| Tagging | removed the `Owner` tag | drift, injected silently |

**The throttle fault is worth dwelling on.** The first attempt wrote 87 small
items in 30 seconds and produced **zero** throttles. A new, idle DynamoDB table
banks up to **300 seconds** of unused write capacity, so a trickle never
throttles however under-provisioned it looks. Items had to be sized to ~8 WCU
and written concurrently to drain the burst first. A synthetic load test gets
this wrong; a production incident does not.

![Alarm](blog/screenshots/55-cloudwatch-alarm-dlq.png)
*Read the Details panel: **Actions: No actions.** The alarm notifies nobody. The
agent criticised this itself, unprompted.*

![SQS](blog/screenshots/56-sqs-queues-dlq.png)
![DynamoDB](blog/screenshots/57-dynamodb-throttles.png)

![Lambda logs](blog/screenshots/54-cloudwatch-logs-valueerror.png)
*The raw events the agent consumed. **10 `ValueError`s** — `malformed-0` to `-4`,
each twice, which is `maxReceiveCount=2` working. 5 × 2 = 10 errors = 5 in the
DLQ. The arithmetic closes.*

Two line numbers appear across the investigations — **43** and **58**. Both are
correct: line 43 is the `raise ValueError(...)`, line 58 the calling frame.
Different frames of one traceback.

---

## 8. What the agent found

### Asked directly

It identified the fault-injection session **by role name and source IP**, quoted
`scanner.py` at the raise site, and judged the DLQ and DynamoDB symptoms
**independent** rather than assuming a shared cause. Two alarms in the same
minute is the single most common way a human RCA goes wrong.

Its first move was to ask, not assume:

> *"Tracing one root cause across the alarm, DLQ, Lambda duration and DynamoDB
> throttling is open-ended work. Should I open a tracked investigation, or dig
> into it here in chat?"*

### Triggered by the alarm

![Findings](blog/screenshots/23-investigation2-findings.png)
![Mitigation](blog/screenshots/24-investigation2-mitigation.png)

Conclusion: **"No immediate change is needed."**

It noticed the ticket's start time (16:19) matched no activity in the telemetry —
the real events were 04:23–04:30 UTC. It found the removed `Owner` tag without
being asked. It criticised the alarm for having no actions. And it labelled its
own fault-injection theory **unproven**, supported *"only by timing and session
name."*

### It pushed back

Asked to post a root-cause summary, its internal reasoning was:

> *"I should flag to the user that I haven't actually performed any
> investigation in this conversation — they're asking me to post a 'root cause'
> claim I have no basis for verifying."*

**An agent that declines to act, and says why, is worth more than one that always
proposes a fix.**

---

## 9. Datadog: registered, correlated in chat, not used by the investigations

> **Correction, 2026-12-07.** This section originally presented the Datadog
> comparison below as independent corroboration of the agent's investigation.
> Re-reading `agent-transcripts/investigation-journal.json` and
> `investigation-2-journal.json`, that is wrong on two counts, and the blog post
> has been corrected to match.
>
> 1. **The agent did not query Datadog during either investigation.** Every
>    Datadog mention in both journals is either CloudTrail noise from
>    `DatadogAWSIntegration` polling AWS APIs -- which the agent explicitly
>    dismissed as unrelated to the failures -- or a skill document describing the
>    integration. The comparison below came from a separate chat session.
> 2. **The two sources are not independent.** The Datadog AWS integration is
>    CloudFormation-deployed and forwards CloudWatch Logs and CloudTrail events
>    into Datadog. Both views share an origin, so agreement between them is not
>    corroboration.
>
> What the comparison *does* show is that the agent can query an MCP capability
> provider on request, and that it noticed mid-run it had compared two different
> accounts and corrected itself. That is worth keeping. It is not two-source
> validation.


![Consent](blog/screenshots/34-datadog-oauth-consent.png)
![Read-only selected](blog/screenshots/35-datadog-oauth-readonly-selected.png)
*Two profiles offered: **Full access** — 108 read, **146 write**, including
sensitive permissions — or **Limited** — 105 read, 0 write. Read-only is the
right answer; an agent correlating telemetry has no business writing to Datadog.
The wide option is the default.*

Datadog registers as an **MCP server**, not a console OAuth integration. Two
steps, easily confused: `RegisterService` puts it in the account,
`AssociateService` attaches it to the agent space. After only the first, the
agent said:

> *"Datadog isn't connected to this agent space... I won't guess at Datadog contents."*

![Correlation](blog/screenshots/39-datadog-cloudwatch-correlation-final.png)

**77 tool calls, 3 sub-agents.** Mid-run it caught that it had compared
*different accounts*, said so, and re-ran the CloudWatch side correctly.

| Signal | Datadog | CloudWatch |
|---|---|---|
| Lambda invocations / errors | 20 / ~10 | 20 / 10 |
| DynamoDB write throttles | 381 | 381 |
| EC2 average CPU | ~0.23% | 0.228% |

**Only CloudWatch saw** the *cause* — the malformed messages, the traceback, the
firing alarm, the capacity mode, the tags.
**Only Datadog saw** all three accounts in one view, including DR.
**Neither saw** traces (the Lambda is uninstrumented), memory or disk, or **any
alarm on either symptom that actually occurred**.

It also found that **Datadog is not collecting SQS metrics for the dev account** —
the queues clearly had traffic and `aws.sqs.*` returned nothing.

---

## 10. Approval and attribution

**This is the part worth keeping.**

![Approval card](blog/screenshots/26-approval-card.png)
*Captured **before** approving. Tool name, summary, risk assessment, blast
radius, rollback notes, and advisory text telling the operator to verify the
agent's conclusions.*

![CloudTrail](blog/screenshots/31-cloudtrail-approval-attribution.png)

```json
"eventName": "UpdateApprovalAction",
"requestParameters": {
  "singleUse": true,
  "action": "APPROVED",
  "finalPattern": {
    "tool": "add_servicenow_incident_note",
    "argumentPins": {
      "sys_id": "HIDDEN_DUE_TO_SECURITY_REASONS",
      "thread": "HIDDEN_DUE_TO_SECURITY_REASONS",
      "note":   "HIDDEN_DUE_TO_SECURITY_REASONS"
    }
  }
}
```

**`singleUse: true` with pinned arguments is the control that makes this
defensible.** The approval authorises *that exact call, with those exact
arguments, once*. It is not a standing grant. It is not a role the agent holds.

**11:45:03** approved → **11:45:06** the work note lands. Three seconds.

![Work note](blog/screenshots/33-servicenow-rca-work-note.png)
*In `work_notes`, not customer-visible, sitting above two human *Field changes*
entries from the day before — so the machine's contribution is visually distinct.*

### Then it created its own ticket

![Approval to create](blog/screenshots/119-e2e-approval-create-incident.png)

Later in the lab the agent raised `INC0010002` itself, with a description it
wrote from its own investigation:

> *"CloudWatch alarm opsagent-poc-dlq-not-empty in ALARM: 5 poison messages stuck
> in SQS DLQ opsagent-poc-worker-dlq"*

Compare that to `INC0010001`, which a human typed. **That's the gap closed** —
the workflow files its own work.

---

## 11. Microsoft Teams

![Installing the app into the channel](blog/screenshots/141-teams-pick-channel.png)
*Installing the app into the team that owns the channel. Tenant approval alone
leaves `BotNotInConversationRoster`.*

![Registered](blog/screenshots/107-teams-registered.png)
![Association](blog/screenshots/143-teams-assoc-complete.png)

**Teams has two consent gates, not one** — and that's good design:

1. **AWS side** — Entra admin consent, then a bot account authorisation
2. **Channel side** — the agent posts an authorization card *into the channel*
   and will not say anything else until a channel member accepts it

![Authorization card](blog/screenshots/150-teams-authorize-card.png)
![Authorized](blog/screenshots/158-teams-auth-outcome.png)
*An AWS admin cannot push an agent into a Teams channel without someone in that
channel agreeing.*

![Investigation card](blog/screenshots/171-teams-investigation-update.png)
*The full card: findings, a mitigation plan, an embedded metric chart — and its
own **declared gaps**. It still won't overclaim: "Strong hypothesis, not proven."*

**Teams receives *investigations*, not *chats*.** Every earlier run in this lab
chose "keep digging here" over "open an investigation", which is why the channel
stayed silent for an hour. That distinction matters more than it sounds.

**Bidirectional chat is impossible today.** The console auto-creates a role and
attaches `AIDevOpsChannelAccessPolicy` — **a managed policy AWS has never
published** (`NoSuchEntity`). Nobody can enable it. Standard channels couldn't
use it anyway; it needs a private or shared channel.

---

## 12. CloudWatch Omni

![Overview](blog/screenshots/63-cloudwatch-omni-overview.png)
![Trial terms](blog/screenshots/64-omni-free-trial-terms.png)
*The $1,000 is a **credit**, not a charge. And it's beside the point: Omni
pricing is entirely usage-based — $0.50/GB ingestion, $0.030/GB-month storage,
**UI queries free** — with no fixed, per-space or per-domain fee.*

**Enabling it is not a toggle.** The org-level path creates a permanent global
sign-in URL and several IAM roles.

![Org domain](blog/screenshots/70-omni-domain-created.png)
![Space error](blog/screenshots/77-omni-space-error-details.png)

Creating a space failed with **"Target account is not a member of the caller's
organization"** — which is **false**. Verified four ways. Reproduced via API
against all three accounts: both member accounts fail identically, while the
management account returns a *correct, different* error. The API works; its
membership lookup doesn't.

**The account-level path works.** `CreateDomain` with `identityProviders: ["IAM"]`
inside the sandbox, a role with the three managed Omni policies, `CreateSpace` —
**ACTIVE first try**.

![Omni with no instrumented services](blog/screenshots/95-omni-application-map.png)
*Application map, Services, Alerts, Dashboards, Agents — **all empty**. Not a
fault. Omni reads **OpenTelemetry**; the workload is uninstrumented.*

![PromQL](blog/screenshots/101-omni-promql-answer.png)

**But the metric plane works with no instrumentation at all.** Asked in plain
English, Omni **wrote the PromQL itself**:

```promql
sum by (TableName) (sum_over_time(WriteThrottleEvents{
  "@instrumentation.@name"="cloudwatch.aws/dynamodb",
  TableName=~"opsagent-poc.*"}[5m])) / 300
```

`20 returned · 1.06s`. Throttles peak at **1.25/s**, Lambda errors flat at
**0.017/s**, data points **only between 04:25 and 04:31 UTC** — precisely the
fault window. It noted the gap was *"no reported metrics, not zeros"*.

**The practical distinction:** Omni's **metric plane** works against existing
CloudWatch data for free. Its **service, topology and trace views** need OTel
instrumentation you don't have. That's the single most useful thing the Omni
portion of this lab produced.

---

## 13. Making it automatic

Everything above was triggered by hand. The missing piece was small:

```
CloudWatch alarm → EventBridge → ops-agent-alarm-bridge → webhook → investigation
```

Built as a Lambda reusing an existing execution role, so no new IAM. Three
things had to be worked out:

| | |
|---|---|
| Auth | `Authorization: Bearer <key>` — **not** `x-api-key` |
| Required schema | `eventType`, `incidentId`, `action`, `priority` |
| `action` enum | `created` / `updated` / `closed` / `resolved` |

**Without that exact shape the webhook returns HTTP 200 and silently creates
nothing.** It tells you in the response body, which is easy to miss.

![Auto-triggered](blog/screenshots/172-teams-auto-triggered.png)

Result, with no human anywhere in the chain:

- An investigation opened by itself
- A second event carrying the same `incidentId` came back **LINKED**, not
  duplicated — *"It fired about 47 seconds after the primary... same root cause"*
- And **change correlation**: *"At 04:26:21 Terraform cut the
  `opsagent-poc-worker` visibility timeout from 360s to 90s."* Nobody asked it
  to look. It found the config change that preceded the failure.

**Production note:** EventBridge **API Destinations** would do this with no
Lambda at all. And this rule lives in the hub, so it only sees hub alarms —
spoke alarms need a rule per account or the bridge deployed per account.

---

## 14. Scorecard

| | Status |
|---|---|
| Hub-and-spoke deploy, 3 accounts | ✅ |
| Agent investigates across accounts | ✅ |
| Datadog ↔ CloudWatch correlation | ✅ |
| Agent **creates its own ticket**, sets state, writes RCA | ✅ |
| Approval gate + CloudTrail attribution | ✅ |
| Teams — registered, consented, associated, posting | ✅ |
| Omni — space live, PromQL over real metrics | ✅ |
| **Automatic alarm → investigation** | ✅ |
| **Infrastructure remediation executed** | ❌ never done |
| Systems Manager remediation | ❌ never tested |
| Cross-account centralization / Omni org domain | ❌ AWS-side fault |
| Bidirectional Teams chat | ❌ AWS-side (missing policy) |
| ServiceNow- or Datadog-initiated triggering | ❌ webhooks exist, never fired |

**The honest gap:** the only action ever executed was **writing to a ticket**.
No DLQ purge, no capacity change, no SSM document. We proved the *approval
mechanism*; we did not prove it can fix infrastructure. **If a slide says
"auto-remediation", it is currently unsupported.**

---

## 15. Issues and how they were resolved

62 logged in full in `TROUBLESHOOTING_LOG.md`. The ones worth knowing:

| Area | Problem | Resolution |
|---|---|---|
| Terraform | Plan never clean | `awscc` returns server-side defaults (`skill_type`, `status`, `tools`) — declare them |
| SQS | `CreateEventSourceMapping` rejected | Visibility timeout must be **≥ the Lambda timeout** |
| DynamoDB | Throttle test produced zero throttles | 300 s of banked burst capacity — size items up, go concurrent |
| ServiceNow | OAuth rejected | Three settings, no doc lists them together |
| Datadog | MCP registration rejected | Documented path is deprecated; AWS's error names the replacement |
| Datadog | "Not connected" after registering | `RegisterService` ≠ `AssociateService` |
| Approvals | "Response was malformed" | **Unresolved** — had to use the operator web app |
| Approvals | Chat invisible in the operator app | API-created chats need a `userId`, or the approval is unapprovable |
| Evidence | **Signing secret visible in a screenshot** | Quarantined; added base64 + 32-hex redaction patterns |
| Evidence | **Account ID survived redaction everywhere** | AWS renders it in a **closed shadow root** — covered with an overlay |
| Omni | Org space "not a member" | **Unresolved at org level**; account-level path works |
| Omni | Missing service-linked roles | `AWSServiceRoleForObservabilityAdmin` absent in a spoke despite docs saying it's automatic |
| Teams | Personal account rejected | Consumer accounts have no tenant; used the tenant-native Global Admin |
| Teams | Tenant had zero licences | Admin-centre purchase failed; the **public signup page worked**, into the same tenant |
| Teams | `BotNotInConversationRoster` | Install the app into the team that owns the channel |
| Teams | Bidirectional role never created | **`AIDevOpsChannelAccessPolicy` does not exist** — an AWS bug |
| Webhook | 200 but nothing happened | Wrong payload schema; the response body says so quietly |

**Two genuine AWS bugs found:** the missing `AIDevOpsChannelAccessPolicy`, and
organization-scoped `observabilityadmin` operations silently failing while their
account-scoped equivalents work on the first call.

---

## 16. What would have made this easier

- **Check the service's own API shapes before trusting docs.** Three dead ends
  (Datadog MCP path, Teams registration, the webhook schema) were resolved in
  minutes by reading the model rather than the documentation.
- **Capture secrets-bearing screens last, or not at all.** Two credentials were
  photographed before the redaction patterns covered them.
- **Treat "API change" and "portal change" identically for evidence.** Splitting
  them meant a dozen changes had text logs and no screenshot until the end.
- **Test the account-level path before declaring an org-level blocker fatal.**
  Omni was called unfixable twice; the account-level route worked first try.
- **Choose "open an investigation" over "answer in chat"** when anything should
  reach Teams, ServiceNow or the backlog. Chat leaves no trace outside the app.
- **Expect two consent gates per SaaS integration**, not one.

---

## 17. What we missed

- **Remediation.** The headline gap. One SSM document executed under approval
  would convert this from monitoring to operations.
- **ServiceNow- and Datadog-initiated triggering.** Both webhooks exist and were
  never fired. A ServiceNow Business Rule posting to its webhook is the last
  piece of the "incident-driven" story.
- **OpenTelemetry instrumentation.** Without it: no traces, no service map, and
  most of Omni stays empty.
- **A dedicated ServiceNow integration user.** The agent's work notes are stamped
  `admin`, indistinguishable from a human's. AWS-side attribution is perfect;
  ServiceNow-side is absent.
- **`lambda:GetFunction`** is missing from `AIDevOpsAgentAccessPolicy`. The agent
  worked around it and still reached the right conclusion.

---

## 18. Cost — measured, and a lesson about measuring

| Day | Total |
|---|---|
| Dec 2–4 (baseline, before the lab) | ~$0.65 – $0.72 / day |
| Dec 5 — everything deployed | **$0.61** |
| Dec 6 — investigations run | **$16.65** |
| Dec 7 | **$4.91** |

```
$20.39  AWSDevOpsAgent   5 investigations + ~10 chats   ≈ $4 per investigation
 $0.61  EC2, EBS, CloudWatch logs, S3, DynamoDB
───────
~$21    attributable to this lab.  Credits applied: $0
```

**Deploying cost nothing. Running the agent cost everything.** Dec 5 — the day
the entire hub-and-spoke, workload, StackSet and every integration went in —
came to $0.61, *below* the pre-existing daily baseline. The cost arrived on
Dec 6 when investigations started.

### A lesson about Cost Explorer

These figures were reported twice during the lab and were wrong both times.
Dec 6 read **$12.71** six hours into the day and settled at **$16.65**;
investigations run late evening local time landed on the *following* UTC day and
appeared only later.

**Cost Explorer takes roughly 24 hours to settle.** Treat any same-day figure as
a floor, not a total. A budget alert at 80% of $30 was what finally surfaced the
real number.

### The $1,000 CloudWatch Omni credit does not apply

It offsets **OpenTelemetry ingestion only** — data pushed *into* Omni. Omni bills
four ways:

| Dimension | Rate | Credit applies |
|---|---|---|
| OTel ingestion | $0.50/GB; spans $0.35–0.15/GB | ✅ |
| Storage | $0.030/GB-month | ❌ |
| Queries | $0.005/GB scanned — **UI queries free** | ❌ |
| Centralization copies | first free, then $0.05/GB | ❌ |

This lab ingested **zero** OTel. Reading existing CloudWatch data through the
dataset integration is free and is not ingestion, so the credit had nothing to
offset. **Ops Agent has no credit and no free tier** — the two are separate
services.

### What this means at scale

**~$4 per investigation** is the extrapolation figure. At 200 accounts,
auto-investigating every alarm is the expensive mistake.

Two controls proved out here:

- **`incidentId` deduplication** — a repeat event returned **LINKED** rather than
  opening a second investigation, so a flapping alarm does not bill repeatedly.
- **Event-pattern scoping** — the trigger rule initially matched *every* alarm in
  the hub account, which would have auto-investigated unrelated production
  alarms. Scope the pattern before enabling anything like this.

### Free at rest

Agent space, skills, triggers, associations, capability providers, Omni domains
and spaces all cost **$0** when idle. You can onboard every account and wire
every integration without spending anything. Billing starts when the agent
thinks.

## 19. The security model

This is the section that earns approval.

| Control | What it does |
|---|---|
| **Agent space** | the blast-radius boundary — which accounts, which capabilities, whose approvals |
| **`singleUse: true`** | an approval authorises one call, once |
| **`argumentPins`** | …with those exact arguments. Not a standing grant |
| **`sts:SetSourceIdentity`** | the operator's name reaches CloudTrail. Omit it and attribution dies |
| **`aws:SourceAccount` + `aws:SourceArn`** | confused-deputy protection, no role chaining, no ExternalId |
| **Read-only consent** | Datadog granted 105 read / 0 write when 146 write was on offer |
| **Two-sided Teams consent** | an AWS admin cannot push the agent into a channel unilaterally |
| **Safety gates held** | creating IAM identities, granting roles, typing stored credentials and approving the agent's own actions were all blocked and **not circumvented** |

---

## 20. Recommendations

1. **Prove one SSM remediation under approval.** The single test that changes
   what you can claim.
2. **Pilot one OU**, 10–20 accounts. The StackSet makes expansion free.
3. **Two agent spaces** — prod and non-prod. Different blast radius, different
   approvers. Not one space for everything.
4. **Gate by blast radius, not category.** Creating a ticket is harmless; purging
   a queue is not. Uniform gating is what makes these systems annoying.
5. **Use EventBridge API Destinations**, not a Lambda, for the alarm bridge.
6. **Consume Compute Optimizer** rather than rebuilding right-sizing. The agent's
   value is explaining, ticketing and executing — not computing recommendations.
7. **Measure cost per investigation in the pilot** before anyone asks.

---

## Appendix — screenshot index

147 captures in `screenshots/`. Those embedded above carry the narrative; the
remainder document intermediate steps, retries and failure states.

| Range | Subject |
|---|---|
| `00`–`06` | Terraform apply, agent space, operator app, topology |
| `09`–`18` | Capability providers, webhook creation |
| `19`–`25` | ServiceNow OAuth, incident, investigation findings |
| `26`–`33` | Approval card, CloudTrail attribution, RCA work note |
| `34`–`39` | Datadog consent, read-only choice, correlation |
| `46`–`62` | Cloud integrations, workload, logs, alarm, DLQ, throttles |
| `63`–`101` | CloudWatch Omni: evaluation, org failure, account-level success, PromQL |
| `102`–`158` | Microsoft Teams: registration, licensing, association, authorization |
| `159`–`164` | IAM roles and M365 licence created via API |
| `165`–`172` | End-to-end incident workflow, automatic triggering |

**Withheld** in `_unredacted/`: `14-`, `16-`, `17-` — the webhook credential
screen displays a signing secret in plaintext.

**Companion documents:** `TROUBLESHOOTING_LOG.md` (62 issues with causes and
fixes) · `ACTION_ITEMS.md` (what's open, teardown steps) ·
`AWS_SUPPORT_CASE.md` (the org-scoped fault, with elimination evidence).
