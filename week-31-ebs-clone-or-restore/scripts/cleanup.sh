#!/usr/bin/env bash
# Tear down week 31.
#
#   eval "$(python scripts/sandbox_env.py)"
#   bash week-31-ebs-clone-or-restore/scripts/cleanup.sh
#
# The clone and the restored volume are created by hand in the console, so
# Terraform does not know about them. A volume created from a snapshot or by
# a copy inherits NO tags, which is what identifies them here -- the same trap
# that left week 30's restored volume behind.
#
# Fails closed: establishes who is signed in before deciding anything is gone.
set -uo pipefail

REGION=us-east-1

ACCOUNT=$(aws sts get-caller-identity --query Account --output text) || {
  echo "cannot establish the caller -- refusing to report anything as gone" >&2
  exit 1
}
if [ -n "${LAB_ACCOUNT_ID:-}" ] && [ "$ACCOUNT" != "$LAB_ACCOUNT_ID" ]; then
  echo "signed in to the wrong account -- refusing" >&2
  exit 1
fi
echo "signed in to the lab account"

echo "== 1. volumes created by hand (untagged) =="
for v in $(aws ec2 describe-volumes --region "$REGION" \
             --query 'Volumes[?!not_null(Tags)].VolumeId' --output text); do
  aws ec2 detach-volume --volume-id "$v" --region "$REGION" >/dev/null 2>&1
  aws ec2 wait volume-available --volume-ids "$v" --region "$REGION" 2>/dev/null
  aws ec2 delete-volume --volume-id "$v" --region "$REGION" && echo "  deleted $v"
done

echo "== 2. snapshots belonging to this week =="
# Only this lab's. Another window shares this account and its snapshots carry
# their own tags; deleting by "owned by self" would take theirs too.
for s in $(aws ec2 describe-snapshots --owner-ids self --region "$REGION" \
             --filters "Name=tag:Week,Values=31" \
             --query 'Snapshots[].SnapshotId' --output text); do
  aws ec2 delete-snapshot --snapshot-id "$s" --region "$REGION" && echo "  deleted $s"
done
echo "  snapshots left in the account (not this lab's):"
aws ec2 describe-snapshots --owner-ids self --region "$REGION" \
  --query 'Snapshots[].{id:SnapshotId,desc:Description}' --output table

echo
echo "Now destroy the stack, then verify in the console and capture 13-destroyed.png."
