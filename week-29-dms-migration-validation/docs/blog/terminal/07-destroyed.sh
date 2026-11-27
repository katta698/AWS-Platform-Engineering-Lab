# Who is asking. A check pointed at the wrong account reports "gone" for
# something that is still running. The account number is masked, not the role.

aws sts get-caller-identity --query Arn --output text | sed 's/[0-9]\{12\}/***/'

# Nothing left, asked of the API rather than read from the destroy output.

aws dms describe-replication-instances --region us-east-1 \
  --query 'ReplicationInstances[].ReplicationInstanceIdentifier'

aws dms describe-endpoints --region us-east-1 \
  --query 'Endpoints[].EndpointIdentifier'

aws rds describe-db-instances --region us-east-1 \
  --query 'DBInstances[].DBInstanceIdentifier'

aws lambda list-functions --region us-east-1 \
  --query 'Functions[?starts_with(FunctionName,`week29`)].FunctionName'

aws ec2 describe-security-groups --region us-east-1 \
  --query 'SecurityGroups[?starts_with(GroupName,`week29`)].GroupName'

# Snapshots outlive the instance that made them and keep charging, so they
# are worth asking about separately.

aws rds describe-db-snapshots --region us-east-1 --snapshot-type manual \
  --query 'DBSnapshots[].DBSnapshotIdentifier'
