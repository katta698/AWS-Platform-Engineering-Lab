# Implementation guide

How to rebuild this lab. The blog post explains why it is shaped this way; this
file is the mechanics.

The lab was torn down on 2026-12-07. Everything below was run against live
infrastructure before that, but nothing here has been re-verified since, so
treat version numbers and console paths as a starting point.

## What it costs to run

Deploying cost **$0.61** on the day the whole estate went in. Agent usage came
to **$20.39** for five investigations and about ten chat sessions. The agent is
the only meter that matters; everything else rounds to nothing.

Two cost traps worth knowing before you start:

- **Cost Explorer takes about 24 hours to settle.** A same-day figure is a
  floor, not a total. One day read $12.71 six hours in and settled at $16.65.
- **Scope the EventBridge rule narrowly.** A broad pattern opens an
  investigation per matching alarm, and each one bills. The first version of
  the rule here matched every alarm in the account.

Set a budget alert before the first apply.

## Prerequisites

| | |
|---|---|
| Accounts | Three: one hub, two spokes. Organizations with all features enabled. |
| Region | `us-east-1` throughout. The agent space region is pinned into `aws:SourceArn`; a mismatch breaks the trust policy silently. |
| Terraform | `>= 1.6`, with the `awscc` provider — the agent space resources are not in `aws`. |
| Python | 3.11+ for the scripts. |
| ServiceNow | A Personal Developer Instance is enough. You need OAuth configured — three separate settings, and no single doc lists them together. |
| Microsoft 365 | A tenant with at least one Teams licence. A personal Microsoft account has no tenant and cannot be used. |
| Datadog | Optional. Registered here as an MCP capability provider. |

## Layout

```
terraform/environments/dev/hub/        agent space, skills, IAM, EventBridge
terraform/environments/dev/workload/   the fragile workload and its faults
stacksets/                             the two spoke roles
lambda/alarm_bridge/                   CloudWatch alarm -> incident schema
lambda/dlq_validator/                  the consumer that fails on purpose
scripts/                               fault injection, agent queries, evidence, teardown
```

## Deploy

### 1. Spoke roles, first

The StackSet creates two roles per spoke account:

- `DevOpsAgent-ReadOnly-Spoke` — investigation
- `DevOpsAgent-ElevatedAction-Spoke` — approved actions, tag-gated

```bash
aws cloudformation create-stack-set \
  --stack-set-name devops-agent-spoke-roles \
  --template-body file://stacksets/devops-agent-spoke-roles.yaml \
  --capabilities CAPABILITY_NAMED_IAM \
  --parameters ParameterKey=AgentSpaceAccountId,ParameterValue=<HUB_ACCOUNT> \
               ParameterKey=AgentSpaceRegion,ParameterValue=us-east-1 \
               ParameterKey=CreateElevatedRole,ParameterValue=true
```

Both roles trust `aidevops.amazonaws.com` for `sts:AssumeRole`,
`sts:SetSourceIdentity` and `sts:TagSession`, with `aws:SourceAccount` and
`aws:SourceArn` pinned to the agent space.

**Omit `sts:SetSourceIdentity` and attribution dies silently.** Everything still
works; CloudTrail just records a role instead of a person, which defeats the
point of the approval gate.

The elevated role deliberately avoids the managed `AIDevOpsAgentActionsPolicy`
(all actions, all resources). Its mutations require
`aws:ResourceTag/ops-agent-managed=true`, and `sqs:PurgeQueue` is further
restricted to `*-dlq` names.

### 2. Hub

```bash
cd terraform/environments/dev/hub
cp terraform.tfvars.example terraform.tfvars   # fill in real account IDs
terraform init && terraform apply
```

`terraform plan` will not be clean unless you declare the server-side defaults
`awscc` returns — `skill_type`, `status` and `tools`. They are declared
explicitly in `agentspace.tf` and `skills.tf` for this reason.

Keep the heredoc content of skills in separate files. Inline heredocs produce a
phantom diff on Windows from CRLF versus LF.

### 3. Workload

```bash
cd ../workload
cp terraform.tfvars.example terraform.tfvars
terraform init && terraform apply
```

This is deliberately fragile: a DynamoDB table at 1 WCU with no autoscaling, an
SQS queue feeding a Lambda consumer that raises on malformed input, and a
dead-letter queue with a CloudWatch alarm on depth.

The queue's `visibility_timeout_seconds` must be **greater than or equal to the
Lambda timeout**, or `CreateEventSourceMapping` is rejected. It is 90 here
against a 60-second function.

### 4. Capability providers

Registration is two calls, and this is the single most common place to get
stuck:

```bash
export AGENT_SPACE_ID=<from terraform output>
python scripts/register_datadog.py
```

`RegisterService` puts the provider in the **account**. `AssociateService`
attaches it to the **agent space**. After only the first, the provider shows as
"not connected" indefinitely with nothing indicating you are one call short.

Choose the **read-only** Datadog access profile. The default offers 108 read and
146 write permissions; an agent correlating telemetry has no business writing.

### 5. The alarm bridge

There is no native EventBridge target for an agent space, so the bridge Lambda
reshapes an alarm state change into the agent's incident schema.

The payload must carry `eventType`, `incidentId`, `action` and `priority`. Miss
one and the webhook returns **HTTP 200 and creates nothing** — the response body
explains why, quietly, and nothing else surfaces it.

Put the webhook key in Secrets Manager. It is a Lambda environment variable here
and that is how it ended up in a screenshot.

## Run an incident

```bash
python scripts/inject_fault.py --dlq        # 5 malformed messages
python scripts/inject_fault.py --throttle   # concurrent writes to a 1 WCU table
```

A first throttle attempt may produce **zero throttles** — DynamoDB banks roughly
300 seconds of burst capacity. Raise item size and concurrency until it bites.

Then wait for the alarm. The investigation opens on its own; watch it in the
operator web app or the Teams channel.

## Validation

| Check | How |
|---|---|
| Investigation opened without a human | A record in the journal with no preceding chat message |
| Cross-account reads | Spoke account IDs in the transcript's tool output |
| RCA is correct | Compare findings against `main.tf`, `inject_fault.py`, `scanner.py` |
| Approval is single-use | CloudTrail `UpdateApprovalAction` → `singleUse: true`, `argumentPins` |
| The human is named | CloudTrail `userIdentity.sessionContext.sessionIssuer.userName` |

Pull transcripts with `python scripts/ask_agent.py`. Capture evidence with
`python scripts/snap.py`, which redacts account IDs, ARNs, GUIDs, 32-hex
strings, base64 runs and public IP addresses at capture time.

The AWS console renders the account ID inside a **closed shadow root** that no
injected script can reach; `snap.py` covers it with an overlay instead.

## Known blockers

| Area | Symptom | State |
|---|---|---|
| Teams bidirectional chat | `NoSuchEntity` — `AIDevOpsChannelAccessPolicy` does not exist | Unresolved. Not filed with AWS. |
| Organisation-scoped Omni | HTTP 200, empty body, status never changes | Unresolved. Account scope works first try. |
| Programmatic approval | "response was malformed" | Unresolved. Use the operator web app. |
| API-created chats | Approval card invisible, so unapprovable | Needs a `userId` on the chat |

See `TROUBLESHOOTING_LOG.md` for all 64 issues.

## Teardown

```bash
scripts/teardown.sh
```

**Do not pass `--yes`** until the scope is unambiguous. It takes the agent
space, every investigation and the topology with it, and there is no undo.

Terraform does not remove: both Omni domains, the Omni space, Omni IAM roles,
three service-linked roles, and the alarm-bridge Lambda with its EventBridge
rule. Delete those by hand and confirm in Cost Explorer a day later, once the
figures have settled.

Rotate anything the lab touched — the ServiceNow password and the Datadog API
key, at minimum.
