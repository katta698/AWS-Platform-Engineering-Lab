# The console offers a lock duration in whole days: "Min: 1 Day". The API
# takes a full timestamp instead. Is a lock shorter than a day possible?

aws ec2 lock-snapshot --region us-east-1 \
  --snapshot-id snap-0a5ea3d89c4fc80b6 \
  --lock-mode governance \
  --expiration-date "2026-12-02T01:00:00" 2>&1 | tail -2
