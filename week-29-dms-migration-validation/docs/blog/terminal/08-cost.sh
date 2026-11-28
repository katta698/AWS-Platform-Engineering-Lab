# What the lab actually cost, from the bill. The account filter lives in
# cost-filter.json so the account id never reaches the screen.

aws ce get-cost-and-usage --region us-east-1 \
  --time-period Start=2026-11-26,End=2026-11-29 \
  --granularity MONTHLY --metrics UnblendedCost \
  --filter file://cost-filter.json \
  --group-by Type=DIMENSION,Key=SERVICE \
  --query 'ResultsByTime[0].Groups[?to_number(Metrics.UnblendedCost.Amount)>`0`].
           [Keys[0],Metrics.UnblendedCost.Amount]' \
  --output table

# A figure read once is an estimate. Both readings, eleven hours apart:

python ../../../scripts/show_cost.py
