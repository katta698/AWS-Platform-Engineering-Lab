# Week 29 figure plan

Written before deploying. `scripts/check_figures_before_destroy.py` reads this
file and refuses teardown while a declared slot is missing.

Target is 4-7 figures in the published post. Slot 01 is the HCP run, every
week, captured at the moment of the apply.

When the week's point is that something RUNS, a figure must show it mid-run.
Here that is slot 04: the task in the console with replication still ongoing.
What it caught is better than planned — the run without the type rule, showing
a full load at 100% beside the status `Load completed with errors`.

| # | File | Section | What it shows | Source | When |
|---|------|---------|---------------|--------|------|
| 01 | `01-hcp-runs.png` | Implementation | The HCP run against the **sandbox** account, plan then apply | HCP | **at the moment of the apply** |
| 02 | `02-hcp-variables.png` | Implementation | Workspace variables — the sandbox role ARN, masked, no stored keys | HCP | at the apply |
| 03 | `03-endpoints-connected.png` | Implementation | Both DMS endpoints with a successful connection test | **AWS console** | after apply |
| 04 | `04-load-completed-with-errors.png` | Validation | The task live, full load at 100% and CDC ongoing, status `Load completed with errors` | **AWS console** | **while it runs** |
| 05 | `05-table-statistics-validated.png` | Validation | Table statistics: load complete, 100%, and the validation column beside it | **AWS console** | after the load |
| 06 | `06-complete-but-empty.png` | Validation | **The week.** The same load with and without the type rule: 100% complete over an empty target, then 6,020 rows validated | **Real terminal** | after validation |
| 07 | `07-destroyed.png` | Cleanup | Nothing left in the sandbox, queried against the API | **Real terminal** | after destroy |
| 08 | `08-cost.png` | Security and Cost | The bill for the sandbox account, DMS and RDS lines, beside both readings | **Real terminal** | **after teardown + 2 days** |

Figure 06 carries the finding: a task that reports complete beside rows that do
not match. If validation reports zero mismatches, that is the result and the
post says so — the claim is "complete and correct are different questions",
not "DMS corrupts data".

That is what happened. Validation found zero mismatches once the type rule was
in place, so slot 06 is the pair: the same load without the rule, which
reported 100% complete over an empty target, and with it, which validated
6,020 rows. The failing half is reproduced by
`scripts/reproduce_mapping_failure.py` rather than quoted, because the first
run's task was replaced and took its log stream with it.

Figure 08 is filtered by `LINKED_ACCOUNT`, not by service, the filter held in
`cost-filter.json` so the account id never reaches the frame. The assumption
behind filtering that way, that everything in the sandbox is this lab, turned
out to be not quite true: a `projectebs-config` bucket from August contributes
$0.0001 of S3. The figure shows that line rather than hiding it.

It is a real terminal rather than a console shot, which is what weeks 25 and 27
did too. A Cost Explorer deep link ignores its own date parameters and renders
the graph as Access denied under a federated session, so the console route
produces a picture of the wrong period.

## Console deep links

    https://us-east-1.console.aws.amazon.com/dms/v2/home?region=us-east-1#endpointList
    https://us-east-1.console.aws.amazon.com/dms/v2/home?region=us-east-1#taskList
    https://us-east-1.console.aws.amazon.com/rds/home?region=us-east-1#databases:

The console runs as the management account. Figures 03-05 need a session in the
**sandbox**, so capture them through a role switch, not the default session.
