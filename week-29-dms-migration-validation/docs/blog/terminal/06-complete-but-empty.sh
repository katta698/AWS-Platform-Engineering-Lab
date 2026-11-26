# The same load, run twice. First without the type rule, recorded at the time.

python ../../../scripts/show_migration.py --before

# Then with it. Both halves measured by the scripts, not read off a screen.

python ../../../scripts/show_migration.py

# Why the first one failed is not in the DMS log. The DMS log says to go and
# look somewhere else.

aws logs filter-log-events --region us-east-1 \
  --log-group-name dms-tasks-week29-dms \
  --filter-pattern '"was errored"' \
  --query 'events[].message' --output text \
  | grep -o "Command failed to load data[^;]*" | head -1

# The reason is in the target database's own log, which DMS never shows you.

LOGS=$(aws rds describe-db-log-files --region us-east-1 \
  --db-instance-identifier week29-dms-target \
  --query 'DescribeDBLogFiles[-2:].LogFileName' --output text)

for f in $LOGS; do
  aws rds download-db-log-file-portion --region us-east-1 \
    --db-instance-identifier week29-dms-target \
    --log-file-name "$f" --output text --query LogFileData
done | grep -o 'ERROR:.*out of range for type bigint' | head -2
