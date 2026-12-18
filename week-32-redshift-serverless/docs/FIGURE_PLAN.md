# Week 32 figure plan

Declared before deploy. `scripts/check_figures_before_destroy.py` refuses
teardown while a slot is neither captured nor retired in
`docs/blog/screenshots/UNUSED.txt` with a reason.

Every annotated figure carries a `.marks.json` with one legend line per badge,
and the post's caption names every badge number.
`scripts/check_figure_annotations.py` enforces both.

| # | File | Section | Shows | Source |
|---|---|---|---|---|
| 01 | `01-hcp-run.png` | Implementation | The apply succeeded, 7 resources | HCP |
| 02 | `02-hcp-variables.png` | Implementation | Where the AWS credentials come from (OIDC, no keys) | HCP |
| 03 | `03-free-trial-offer.png` | Cost | The $300 trial on offer in this account | Console |
| 04 | `04-default-128-rpu.png` | Cost | **The form as it opens: no capacity number at all** | Console |
| 04b | `04b-base-capacity-default.png` | Cost | **"The default value is 128 RPUs"**, in the console's words | Console |
| 05 | `05-workgroup-8-rpu.png` | Implementation | What we asked for instead | Console |
| 06 | `06-usage-limit.png` | Security and Cost | The daily RPU-hour ceiling, action = deactivate | Console |
| 07 | `07-namespace-encrypted.png` | Security | Encryption and the IAM role on the namespace | Console |
| 08 | `08-query-editor-loaded.png` | Validation | Three tables loaded; the analyst's actual view | Console |
| 09 | `09-top-events-revenue.png` | Validation | **The business answer: where the money is** | Console |
| 10 | `10-revenue-concentration.png` | Validation | How much sits in the top 0.1% of events | Console |
| 11 | `11-rpu-idle.png` | Validation | RPU graph flat while nobody is querying | Console |
| 12 | `12-limit-stops-it.png` | Security and Cost | **The cap actually stopping the warehouse** | Console |
| 13 | `13-cost.png` | Cost | What it cost, read from the bill | Console |
| 14 | `14-destroyed.png` | Cleanup | Nothing left running | Console |

## Notes

- 04 and 04b are the point of the week, and 04 was not what the briefing
  predicted. The form opens on an AI-scaling target with no number shown and
  an empty, optional Max capacity. 128 appears only after choosing Base
  capacity. Both captured before changing anything.
- 12 cannot be staged. Breach the limit deliberately, last, after 09 and 10
  are captured -- a deactivated workgroup cannot answer questions.
- 13 is a cost slot: it cannot exist until roughly a day after teardown.
  The Cost Explorer console graph returned Access denied on 2026-12-17 while
  the API read fine. Resolve the console view BEFORE teardown.
