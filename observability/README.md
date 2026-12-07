# Observability Series

A standalone series, separate from the Weekly Lab. Each lab proves one
telemetry or incident-response capability end to end and publishes the
evidence — including whatever did not work.

Cross-cloud by intent: AWS, Azure and GCP, plus the vendors that sit across
them (Datadog, ServiceNow, Microsoft Teams). That is why the series takes a
topic accent on the blog rather than a single cloud's colour.

## The rule for this series

Every lab publishes its failures. A writeup that only shows the wins is
marketing, and the failures are usually the part worth reading — two of the
findings in lab 01 are AWS-side defects that nobody can currently work around.

Each lab folder carries:

| Path | What it holds |
|---|---|
| `docs/LAB_REPORT.md` | The full report, every claim evidenced |
| `docs/TROUBLESHOOTING_LOG.md` | Every issue hit, with cause and resolution |
| `docs/blog/screenshots/` | Curated evidence, served raw to the blog post |
| `terraform/` | The infrastructure, no state, no real tfvars |
| `lambda/`, `scripts/` | Everything needed to rebuild it |

Account IDs, organization IDs, tenant GUIDs and credentials are masked
throughout. `terraform.tfvars.example` carries repeated-digit placeholders.

## Labs

| # | Lab | Proven | Not proven |
|---|---|---|---|
| 01 | [Ops Agent autonomous investigations](01-ops-agent-autonomous-investigations/) | Alarm-triggered investigation, cross-account reads, Datadog ↔ CloudWatch correlation, agent-created ServiceNow incident + RCA, approval with CloudTrail attribution, Teams delivery | Infrastructure remediation, bidirectional Teams chat, org-scoped Omni |

Blog posts for this series use the `obs-NNN-` prefix in
[katta698.github.io](https://github.com/katta698/katta698.github.io) under
`posts/`.
