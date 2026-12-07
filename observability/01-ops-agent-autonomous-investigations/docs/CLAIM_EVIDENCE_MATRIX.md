# Claim-to-evidence matrix

Every substantive claim in the published article, and the artefact that supports
it. Produced retrospectively on 2026-12-07, after a review found that the first
version of the article contained a claim the evidence did not support.

Status values: **Demonstrated** — observed and evidenced in this lab.
**Partial** — observed under narrower conditions than claimed.
**Not demonstrated** — asserted but unsupported.
**Untested** — never attempted.

## Demonstrated

| # | Claim | Evidence | Where |
|---|---|---|---|
| 1 | An alarm opened an investigation with no human involved | Journal record with no preceding chat message; Teams card | `agent-transcripts/investigation-2-journal.json`, `172-teams-auto-triggered.png` |
| 2 | Investigation 2 ran 286 s unattended, 114 records | First and last `createdAt` in the journal: 10:19:53 → 10:24:39 −06:00 | `investigation-2-journal.json` |
| 3 | Investigation 1 ran 665 s, 133 records | Same method: 22:58:16 → 23:09:21 −06:00 | `investigation-journal.json` |
| 4 | The agent read three accounts | Account-ID frequency in one transcript: spoke ×330, hub ×17, DR ×4 | `investigation-journal.json` |
| 5 | Table was 1 WCU with no autoscaling | `write_capacity = 1`, `billing_mode = "PROVISIONED"`, no autoscaling resource | `terraform/environments/dev/workload/main.tf` |
| 6 | Exactly five malformed messages | `for i in range(5)` sending `{"poison": true, "reason": "malformed-i"}` | `scripts/inject_fault.py` |
| 7 | The consumer always rejects them | `raise ValueError("unprocessable message: …")` | `terraform/environments/dev/workload/scanner.py` |
| 8 | A visibility-timeout change preceded the failures | `visibility_timeout_seconds = 90`, reduced from 360 | `main.tf` |
| 9 | 381 write throttles | Symptom record in the journal; CloudWatch metrics for the window | `investigation-2-journal.json` |
| 10 | Approval is single-use and argument-pinned | `"singleUse": true`, `finalPattern.argumentPins` | `cloudtrail-approval.json` |
| 11 | CloudTrail attributes the approval to a person | `sessionIssuer.userName` carries a source identity, not just a role ARN | `cloudtrail-approval.json`, `31-cloudtrail-approval-attribution.png` |
| 12 | Both spoke roles carry confused-deputy guards | `aws:SourceAccount` and `aws:SourceArn` conditions on both trust policies | `stacksets/devops-agent-spoke-roles.yaml` |
| 13 | The elevated role is tag-gated, not blanket | `aws:ResourceTag/ops-agent-managed: 'true'`; `sqs:PurgeQueue` restricted to `*-dlq` | `stacksets/devops-agent-spoke-roles.yaml` |
| 14 | The elevated role avoids `AIDevOpsAgentActionsPolicy` | Inline `ScopedDirectedActions` policy, with the reasoning in a comment | `stacksets/devops-agent-spoke-roles.yaml` |
| 15 | Ticket writes were human-approved, not autonomous | Approval cards plus the CloudTrail `UpdateApprovalAction` | `166-approval-card-onscreen.png`, `cloudtrail-approval.json` |
| 16 | The RCA was written into ServiceNow | Work note on the incident | `33-servicenow-rca-work-note.png` |
| 17 | A CloudWatch alarm cannot reach an agent space directly | The bridge Lambda exists solely to reshape the event | `lambda/alarm_bridge/handler.py` |
| 18 | A wrong payload returns HTTP 200 and creates nothing | Required fields documented in the handler; reproduced during the lab | `lambda/alarm_bridge/handler.py`, issue #18 |
| 19 | Deploy day cost $0.61 | Cost Explorer, settled | `LAB_REPORT.md` §18 |
| 20 | Bidirectional Teams chat cannot be configured | `NoSuchEntity` on role creation; the console names the missing policy | `124-teams-bidirectional-on.png`, `AWS_SUPPORT_CASE.md` |

## Partial

| # | Claim | Limitation | Evidence |
|---|---|---|---|
| 21 | CloudWatch Omni works | Account scope only. Organisation scope failed silently. Mostly empty — the workload was never instrumented for OpenTelemetry. | `77-omni-space-error-details.png`, `95-omni-application-map.png` |
| 22 | The approval gate restricts the exact operation | Demonstrated for a SaaS call (`add_servicenow_incident_note`). Never exercised against an AWS API. | `cloudtrail-approval.json` |
| 23 | Attribution survives to the executed action | CloudTrail attributed the **approval**. No AWS infrastructure action ever ran, so end-to-end attribution is unproven. | — |

## Not demonstrated

| # | Claim as first published | What the evidence shows |
|---|---|---|
| 24 | "Two independent sources agreeing… the numbers cross-validated exactly" | The agent never queried Datadog in either investigation. All 59 Datadog mentions across both journals are CloudTrail noise from `DatadogAWSIntegration` polling AWS APIs — which the agent explicitly dismissed — or a skill document. The comparison came from a separate chat session. |
| 25 | Implied independence of CloudWatch and Datadog | The Datadog AWS integration forwards CloudWatch Logs and CloudTrail events into Datadog. Both views share an origin, so agreement is not corroboration. |
| 26 | "≈ $4 per investigation" | $20.39 covers five investigations **and** roughly ten chat sessions. Cost Explorer does not separate them. The figure cannot be isolated from this data. |
| 27 | "Two genuine AWS bugs found" | Both were written up but never filed. No AWS engineer has reproduced or acknowledged either. They are reproducible observations, not confirmed defects. |

## Untested

| # | Capability | Why it matters |
|---|---|---|
| 28 | Infrastructure remediation | The elevated role was deployed and never exercised. This is the headline gap. |
| 29 | Systems Manager remediation | Never attempted. |
| 30 | Post-remediation health validation and rollback | Both presuppose a remediation step that never ran. |
| 31 | ServiceNow- or Datadog-initiated triggering | Webhooks exist; never fired. |
| 32 | Duplicate / flapping-alarm suppression | No idempotency key implemented. |
| 33 | Enterprise-scale behaviour | Three accounts, one workload, two investigations. Nothing about quotas, throttling or concurrent alarm storms. |
| 34 | RCA accuracy on unfamiliar incidents | The lab's RCA was checkable because I wrote the workload. No ground truth exists for a real estate. |

## Measurements not collected

| Metric | Why | How to get it next time |
|---|---|---|
| Cost per investigation | Investigations and chats billed together | One controlled run performing investigations only |
| Time to detect | Alarm evaluation period not isolated | Record fault-injection timestamp against alarm transition |
| Manual baseline for comparison | No human investigated the same incident | Have an engineer work the same fault, timed |
| Notification latency | Not instrumented | Timestamp the webhook POST against the Teams card |
| RCA accuracy rate | Two investigations, same workload | Sample N incidents, review against human RCAs |

## Evidence not in this repository

Held locally, outside version control, because it contains unredacted material:
raw agent transcripts (`agent-transcripts/`), the unredacted CloudTrail event
(contains the operator's public IP), the command log, and 28 quarantined
screenshots — three of which captured a webhook signing secret before the
redaction patterns covered it.
