#!/usr/bin/env bash
# Tear down week 30, in the one order that does not cost an extra day.
#
#   eval "$(python scripts/sandbox_env.py)"
#   bash week-30-ebs-snapshot-protection/scripts/cleanup.sh
#
# The retention rule goes first. Delete the snapshots while it is still
# active and they land in the Recycle Bin, bill at the normal rate for the
# full retention period, and cannot be taken out early.
#
# Fails closed: it establishes who is signed in before it decides anything is
# gone, because a check pointed at the wrong account reports "gone" for
# something still running.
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

echo "== 1. retention rules =="
for r in $(aws rbin list-rules --resource-type EBS_SNAPSHOT --region "$REGION" \
             --query 'Rules[].Identifier' --output text); do
  aws rbin delete-rule --identifier "$r" --region "$REGION" && echo "  deleted rule $r"
done

echo "== 2. snapshot locks =="
for s in $(aws ec2 describe-locked-snapshots --region "$REGION" \
             --query 'Snapshots[?LockState==`governance`].SnapshotId' --output text); do
  aws ec2 unlock-snapshot --snapshot-id "$s" --region "$REGION" >/dev/null \
    && echo "  unlocked $s"
done
# A compliance lock past its cooling-off period cannot be unlocked at all.
# Anything still listed here outlives this teardown, and that is the answer.
aws ec2 describe-locked-snapshots --region "$REGION" \
  --query 'Snapshots[].{id:SnapshotId,state:LockState,until:LockExpiresOn}' --output table

echo "== 3. snapshots =="
for s in $(aws ec2 describe-snapshots --owner-ids self --region "$REGION" \
             --query 'Snapshots[].SnapshotId' --output text); do
  aws ec2 delete-snapshot --snapshot-id "$s" --region "$REGION" \
    && echo "  deleted $s"
done

echo "== 4. volumes created by hand =="
# Terraform owns the source and root volumes and tags both Week=30. A volume
# restored from a snapshot in the console inherits nothing -- no tags at all --
# so "untagged" is what identifies it, and nothing else will remove it.
for v in $(aws ec2 describe-volumes --region "$REGION" \
             --query 'Volumes[?!not_null(Tags)].VolumeId' --output text); do
  aws ec2 detach-volume --volume-id "$v" --region "$REGION" >/dev/null 2>&1
  aws ec2 wait volume-available --volume-ids "$v" --region "$REGION" 2>/dev/null
  aws ec2 delete-volume --volume-id "$v" --region "$REGION" && echo "  deleted $v"
done

echo
echo "Now destroy the stack: terraform -chdir=week-30-ebs-snapshot-protection/terraform/environments/dev destroy"
echo "Then verify in the console and capture 19-destroyed.png."
