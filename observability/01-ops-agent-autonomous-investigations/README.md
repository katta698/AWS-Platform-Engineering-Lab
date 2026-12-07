# 01 — Ops Agent autonomous investigations

Can a CloudWatch alarm, at 02:14 with nobody awake, cause an agent to
investigate across accounts, reach a correct conclusion, record it where the
on-call engineer will find it, and change something only with a named human's
consent?

Most of it, yes. The agent never fixed anything — the only action it ever
executed was writing to a ticket. That gap is the point of the lab.

## Verdict

| Capability | Result |
|---|---|
| Hub-and-spoke across 3 accounts | works |
| Alarm → EventBridge → bridge Lambda → investigation, no human | works |
| Cross-account reads: logs, metrics, tags, CloudTrail | works |
| Datadog ↔ CloudWatch correlation (numbers cross-validated exactly) | works |
| Agent creates its own ServiceNow incident, sets state, writes RCA | works |
| Approval gate, single-use + argument-pinned, CloudTrail attribution | works |
| Teams: registered, consented, associated, posting | works |
| CloudWatch Omni: space live, PromQL over real metrics | account scope only |
| Infrastructure remediation executed | never done |
| Systems Manager remediation | never tested |
| Cross-account centralization / Omni org domain | AWS-side fault |
| Bidirectional Teams chat | AWS-side, missing managed policy |
| ServiceNow- or Datadog-initiated triggering | webhooks exist, never fired |

## Two AWS-side defects found

1. **`AIDevOpsChannelAccessPolicy` does not exist.** The role required for
   bidirectional Teams chat cannot be created — `NoSuchEntity`. The capability
   is unconfigurable by anyone today.
2. **Organization-scoped `observabilityadmin` operations fail silently** while
   their account-scoped equivalents succeed on the first call. Affects the
   centralization rule, `StartTelemetryEvaluationForOrganization`, and the Omni
   org-level space.

Both written up in [`docs/AWS_SUPPORT_CASE.md`](docs/AWS_SUPPORT_CASE.md). Neither was filed with AWS, so treat them as reproducible observations rather than confirmed defects.

## Cost

| | |
|---|---|
| Deploy day (everything, including integrations) | $0.61 |
| Per investigation | ~$4 |
| Agent total, 5 investigations + ~10 chats | $20.39 |
| Credits applied | $0 |

Deploying cost nothing; running the agent cost everything. **Cost Explorer takes
roughly 24 hours to settle** — one day read $12.71 six hours in and settled at
$16.65. Treat any same-day figure as a floor.

At hundreds of accounts the agent is the only meter that matters, which makes the
EventBridge event pattern a cost control, not just a noise control.

## Layout

```
docs/
  LAB_REPORT.md             full report, every claim evidenced
  CLAIM_EVIDENCE_MATRIX.md  every claim mapped to its artefact, including the
                            one the first article got wrong
  IMPLEMENTATION_GUIDE.md   how to rebuild this from scratch
  SCREENSHOT_INDEX.md       what each screenshot proves
  TROUBLESHOOTING_LOG.md    64 issues, cause and resolution
  AWS_SUPPORT_CASE.md       two observations, never filed with AWS
  blog/screenshots/       15 curated, redacted, served raw to the blog
terraform/environments/dev/hub       agent space, skills, IAM, EventBridge
terraform/environments/dev/workload  the workload and its injected faults
lambda/alarm_bridge/     reshapes a CloudWatch alarm into the incident schema
lambda/dlq_validator/    the function that fails on purpose
scripts/                 fault injection, agent queries, evidence capture, teardown
stacksets/               spoke roles
```

## Running it

```bash
cd terraform/environments/dev/hub
cp terraform.tfvars.example terraform.tfvars   # fill in real account IDs
terraform init && terraform apply

export AGENT_SPACE_ID=<the space id from terraform output>
python ../../../../scripts/register_datadog.py
```

Then inject a fault and wait for the alarm:

```bash
python scripts/inject_fault.py --dlq
```

Tear down with `scripts/teardown.sh`. **Do not pass `--yes`** until the scope is
unambiguous — it takes the agent space, every investigation and the topology
with it, and there is no undo.

## The three things that cost the most time

- **A webhook returning HTTP 200 and doing nothing.** Wrong payload schema;
  `eventType`, `incidentId`, `action` and `priority` are all required.
- **`RegisterService` is not `AssociateService`.** A registered capability
  provider shows as *not connected* until it is also associated.
- **Teams licensing.** A personal Microsoft account has no tenant; the admin
  centre's purchase flow failed where the public signup page worked, into the
  same tenant.

## Evidence and redaction

Screenshots are redacted at capture time by `scripts/snap.py`: account IDs,
ARNs, GUIDs, 32-hex strings and base64 runs. The AWS console renders the account
ID inside a **closed shadow root** that no injected script can reach, so it is
covered with an overlay element instead.

Screenshots that captured credentials before those patterns existed are
quarantined and are not in this folder.
