# Screenshot index

41 screenshots, captured during the lab and redacted at capture time by
`scripts/snap.py` (account IDs, ARNs, GUIDs, 32-hex strings, base64 runs and
public IP addresses). The agent-space GUID in two console breadcrumbs was
covered afterwards.

**Naming.** These predate the `NNN-platform-component-testid-description`
convention. They are referenced by name from the published article and the lab
report, so renaming them would break live URLs for no engineering gain. Labs
from 02 onward use the convention.

**No test IDs.** This lab ran before formal test cases were required, so these
cannot be mapped to test IDs retrospectively.

**Not captured:** annotated variants. Originals only.

## Used in the article

| File | Platform | Size | What it proves |
|---|---|---|---|
| `55-cloudwatch-alarm-dlq.png` | aws | 1100x1223 | The DLQ alarm reached ALARM state. This was the agent's only input. |
| `172-teams-auto-triggered.png` | teams | 1100x1173 | The investigation opened with no human involvement, and the card reached Teams. |
| `23-investigation2-findings.png` | aws | 1100x738 | The findings the agent reached, and that it separated the injected fault from the capacity fault. |
| `24-investigation2-mitigation.png` | aws | 1100x1246 | A mitigation plan with blast radius was produced. None of it executed. |
| `108-agentspace-capabilities.png` | aws | 1100x3636 | Which capability providers were registered AND associated to the space. |
| `166-approval-card-onscreen.png` | aws | 1600x1173 | The ServiceNow write was gated: update_servicenow_incident waiting on a human. |
| `168-approval-card-worknote.png` | aws | 1600x1280 | What a reviewer sees before approving: tool, risk, blast radius, rollback. |
| `33-servicenow-rca-work-note.png` | servicenow | 1100x1466 | The RCA was written into the incident. Also shows the admin-stamp flaw. |
| `31-cloudtrail-approval-attribution.png` | aws | 934x3829 | CloudTrail recorded a source identity for the approval, not just a role ARN. |
| `124-teams-bidirectional-on.png` | teams | 1600x2048 | The console names AIDevOpsChannelAccessPolicy, a managed policy that does not exist. |

## Repository only

Supporting evidence kept for completeness. Referenced by
[`LAB_REPORT.md`](LAB_REPORT.md) where relevant.

| File | Platform | Size | Referenced by |
|---|---|---|---|
| `00-terraform-apply.png` | aws | 1100x1357 | report |
| `03-opsagent-space-detail.png` | aws | 565x7069 | report |
| `101-omni-promql-answer.png` | aws | 1100x1031 | report |
| `107-teams-registered.png` | teams | 1100x3537 | report |
| `11-opsagent-add-webhook-dialog.png` | aws | 1050x2084 | report |
| `119-e2e-approval-create-incident.png` | aws | 1100x1613 | report |
| `12-opsagent-webhook-auth-step.png` | aws | 1080x1974 | report |
| `141-teams-pick-channel.png` | teams | 1600x1280 | report |
| `143-teams-assoc-complete.png` | teams | 1090x3668 | report |
| `144-teams-channel-awsops.png` | teams | 1600x1280 | repo only |
| `150-teams-authorize-card.png` | teams | 1100x1026 | report |
| `158-teams-auth-outcome.png` | teams | 1100x1026 | report |
| `171-teams-investigation-update.png` | teams | 1100x1100 | report |
| `26-approval-card.png` | aws | 1100x738 | report |
| `34-datadog-oauth-consent.png` | datadog | 1100x1257 | report |
| `35-datadog-oauth-readonly-selected.png` | datadog | 1080x1974 | report |
| `39-datadog-cloudwatch-correlation-final.png` | datadog | 1100x2042 | report |
| `48-datadog-azure-integration.png` | datadog | 1100x1320 | report |
| `49-datadog-gcp-integration.png` | datadog | 1100x1506 | report |
| `50-datadog-aws-integration.png` | datadog | 1100x1372 | report |
| `54-cloudwatch-logs-valueerror.png` | aws | 1100x1149 | report |
| `56-sqs-queues-dlq.png` | aws | 1100x1223 | report |
| `57-dynamodb-throttles.png` | aws | 831x4812 | report |
| `59-opsagent-capability-providers.png` | aws | 993x4025 | report |
| `61-datadog-infrastructure.png` | datadog | 1100x1497 | report |
| `62-datadog-monitors.png` | datadog | 1100x1533 | report |
| `63-cloudwatch-omni-overview.png` | aws | 1100x1075 | report |
| `64-omni-free-trial-terms.png` | aws | 1100x1149 | report |
| `70-omni-domain-created.png` | aws | 1100x1320 | report |
| `77-omni-space-error-details.png` | aws | 1100x1100 | report |
| `95-omni-application-map.png` | aws | 1600x1300 | report |

## Removed during curation

| File | Why |
|---|---|
| `19-servicenow-incident-p2.png` | Byte-identical to two other captures; all three show a logged-out login screen |
| `20-servicenow-oauth-entity-configured.png` | Same logged-out login screen |
| `21-servicenow-oauth-property.png` | Same logged-out login screen |
| `92-omni-space-signed-in.png` | Product splash screen, no evidential content |
| `96-omni-services.png` | Empty state; `95-omni-application-map.png` makes the same point |
| `05-opsagent-incidents.png`, `06-opsagent-topology.png` | Blank panes with cookie banners |
| `14/16/17-opsagent-webhook-*.png` | Captured a webhook signing secret before the redaction patterns covered it. Quarantined, never committed. |
| `154`/`157`, `155`/`156`, `67`/`68` | Exact duplicate pairs |
