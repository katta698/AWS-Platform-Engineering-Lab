# A clone and a restored volume look identical in the console.
# These two fields are how you tell them apart afterwards.

aws ec2 describe-volumes --region us-east-1 \
  --volume-ids vol-005e0cecc4d80924a vol-0906e3f444bc09a4f \
  --query 'Volumes[].[VolumeId,SourceVolumeId,SnapshotId]' --output text

# And the state the console never shows:

aws ec2 describe-volume-status --region us-east-1 \
  --volume-ids vol-005e0cecc4d80924a vol-0906e3f444bc09a4f \
  --query 'VolumeStatuses[].[VolumeId,VolumeStatus.Details[?Name==`initialization-state`].Status|[0]]' \
  --output text
