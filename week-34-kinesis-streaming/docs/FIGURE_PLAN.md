# Week 34 figure plan

Declared before deploy. `scripts/check_figures_before_destroy.py` refuses
teardown while a slot is neither captured nor retired in
`docs/blog/screenshots/UNUSED.txt` with a reason.

Every annotated figure carries a `.marks.json` with one legend line per badge,
and the post's caption names every badge number
(`scripts/check_figure_annotations.py` enforces both).

| # | File | Section | Shows | Source |
|---|---|---|---|---|
| 01 | `01-hcp-run.png` | Implementation | The apply succeeded | HCP |
| 02 | `02-hcp-variables.png` | Implementation | OIDC credentials, no stored keys | HCP |
| 03 | `03-stream-provisioned.png` | Implementation | Provisioned mode, one shard, 24-hour retention | Console |
| 04 | `04-firehose-source-dest.png` | Implementation | Source is the stream, destination S3, transform enabled | Console |
| 05 | `05-transform-mode-ok.png` | Implementation | `TRANSFORM_MODE=ok` on the function | Console |
| 06 | `06-delivered-objects.png` | Validation | Objects under `delivered/` | Console |
| 07 | `07-athena-rows-before.png` | Validation | **Row count with the transform working** | Console |
| 08 | `08-transform-mode-fail.png` | Validation | The same function, `TRANSFORM_MODE=fail` | Console |
| 09 | `09-metrics-green.png` | Validation | **`DeliveryToS3.Success` and `ExecuteProcessing.Success` while every record is diverted** | Console |
| 10 | `10-stream-active.png` | Validation | The delivery stream reporting **Active** | Console |
| 11 | `11-processing-failed.png` | Validation | **Objects piling up under `processing-failed/`** | Console |
| 12 | `12-athena-rows-after.png` | Validation | **The same query, the same count — nothing new arrived** | Console |
| 13 | `13-alarm-firing.png` | Security | The failure-prefix alarm in ALARM | Console |
| 14 | `14-cost.png` | Cost | What it cost, read from the bill | Console |
| 15 | `15-destroyed.png` | Cleanup | No streams, no delivery streams, no catalogue | Console |

## Notes

- **07, 09, 11 and 12 are the week.** 07 is the baseline; 09 shows the health
  signals during the failure; 11 shows where the records actually went; 12
  shows the analyst's view is unchanged and silent about it. Capture 07
  **before** flipping the mode — once flipped, the "before" row count cannot be
  photographed again without reverting and re-sending.
- 09 must show both metrics in one frame, with the same time window visible as
  11, or the reader cannot tell the green and the diverted records are
  simultaneous.
- 10 matters because "the stream is Active" is what an on-call engineer checks
  first, and it is true the whole time.
- 13 is the deliverable: the alarm counts objects created under
  `processing-failed/`. It counts files, not records. The history strip also
  shows firings from the earlier read-minus-processed alarm, so the caption
  must say which is which.
- 14 is a cost slot and cannot exist until roughly a day after teardown.
- 03 records the capacity mode deliberately: provisioned one shard, not
  on-demand. The cost section depends on the reader seeing which mode was used.
