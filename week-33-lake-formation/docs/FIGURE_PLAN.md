# Week 33 figure plan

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
| 03 | `03-lf-admin-settings.png` | Implementation | Data lake admin set, IAMAllowedPrincipals cleared | Console |
| 04 | `04-s3-location-registered.png` | Implementation | The S3 location registered with Lake Formation | Console |
| 05 | `05-table-columns.png` | Implementation | The table and its columns, salary among them | Console |
| 06 | `06-data-filter.png` | Security | **The filter that excludes salary and limits rows** | Console |
| 07 | `07-grant-select-filtered.png` | Security | SELECT granted with that filter to the restricted role | Console |
| 08 | `08-query-restricted-ok.png` | Validation | **Athena as the restricted role: salary absent, rows limited** | Console |
| 09 | `09-grant-insert.png` | Validation | The same principal also granted INSERT | Console |
| 10 | `10-filter-no-effect.png` | Validation | **The identical query now returning salary** | Console |
| 11 | `11-reverse-order-refused.png` | Validation | The other grant order, refused by AWS | Console |
| 12 | `12-cost.png` | Cost | What it cost, read from the bill | Console |
| 13 | `13-destroyed.png` | Cleanup | Nothing left registered or catalogued | Console |

## Notes

- 08 and 10 are the week. Same query, same user, same table — one extra
  permission between them. Capture 08 **before** granting INSERT; once granted,
  the "before" state cannot be photographed again without revoking.
- 06 must show both the excluded column and the row expression, so the reader
  can see exactly what was asked for before seeing it ignored.
- 11 tests the asymmetry: granting SELECT-with-filter first should make the
  INSERT grant fail. If AWS allows it, that is a finding and the post says so.
- 12 is a cost slot and cannot exist until roughly a day after teardown.
- Lake Formation settings are account-level in a shared sandbox. 03 and 13
  together prove the account was left as it was found.
