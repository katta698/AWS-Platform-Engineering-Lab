#!/usr/bin/env bash
# Fill the MANAGED data volume past the alarm threshold. Run via SSM, never
# interactively -- there is no inbound access to the instance by design.
#
#   aws ssm send-command --instance-ids <id> \
#     --document-name AWS-RunShellScript \
#     --parameters 'commands=["bash -s" ]' --region us-east-1
#
# Only ever touches /data. /data-unmanaged is the negative-test volume and must
# stay healthy, or T16 proves nothing.
set -euo pipefail

TARGET_PCT="${1:-90}"
MOUNT=/data

[ -d "$MOUNT" ] || { echo "no $MOUNT"; exit 1; }

total=$(df -k --output=size "$MOUNT" | tail -1)
used=$(df -k --output=used "$MOUNT" | tail -1)
want=$(( total * TARGET_PCT / 100 ))
need=$(( (want - used) / 1024 ))

if [ "$need" -le 0 ]; then echo "already above ${TARGET_PCT}%"; df -h "$MOUNT"; exit 0; fi

echo "growing usage to ~${TARGET_PCT}% (writing ${need} MiB)"
dd if=/dev/zero of="$MOUNT/ballast.bin" bs=1M count="$need" status=none
sync
df -h "$MOUNT"
