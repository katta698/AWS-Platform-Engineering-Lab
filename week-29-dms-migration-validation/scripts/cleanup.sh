#!/usr/bin/env bash
# Destroy week 29 in the sandbox, then verify against the API.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname "$HERE")"
REGION="${AWS_REGION:-us-east-1}"
NAME="week29-dms"

# The agreed order is deploy, capture, send the draft, then tear down.
echo "==> draft reviewed?"
if [ ! -f "$ROOT/docs/DRAFT_SENT" ]; then
  echo "  no docs/DRAFT_SENT -- the draft URL has not gone to Jay yet."
  [ "${1:-}" = "--force" ] || exit 1
  shift
fi

echo "==> figures captured?"
python "$ROOT/../scripts/check_figures_before_destroy.py" week-29-dms-migration-validation || {
  echo
  echo "REFUSING TO DESTROY: figures above are uncaptured."
  [ "${1:-}" = "--force" ] || exit 1
  shift
}

cd "$ROOT/terraform/environments/dev"
terraform plan -destroy -input=false -out=wk29-destroy.tfplan
terraform apply -input=false wk29-destroy.tfplan
rm -f wk29-destroy.tfplan

echo
echo "==> verifying against the API (sandbox account)"

# Every probe below asks a question whose only safe answers are "present" and
# "absent". A call that FAILS answers neither, so it is reported as a failure
# rather than folded into "gone" -- an expired token otherwise verifies a
# teardown that never happened.
who=$(aws sts get-caller-identity --query Account --output text) || {
  echo "  cannot establish who is asking; the session is not usable."
  echo "TEARDOWN NOT VERIFIED"; exit 1; }
echo "  account: ...${who: -4}"
if [ -n "${LAB_ACCOUNT_ID:-}" ] && [ "$who" != "$LAB_ACCOUNT_ID" ]; then
  echo "  signed in to the wrong account; this check would report gone for"
  echo "  resources that are still running."
  echo "TEARDOWN NOT VERIFIED"; exit 1
fi

rc=0

# Counts a filtered query, failing closed. $1 label, rest the aws argv.
count() {
  label="$1"; shift
  if ! out=$("$@" 2>&1); then
    echo "  CHECK FAILED   $label: $(echo "$out" | head -1)"; rc=1; return
  fi
  if [ "$out" = "0" ]; then
    echo "  gone           $label"
  else
    echo "  STILL PRESENT  $label ($out)"; rc=1
  fi
}

for id in "${NAME}-source" "${NAME}-target"; do
  out=$(aws rds describe-db-instances --db-instance-identifier "$id"           --region "$REGION" 2>&1)
  if [ $? -eq 0 ]; then
    echo "  STILL PRESENT  db instance $id"; rc=1
  elif echo "$out" | grep -q "DBInstanceNotFound"; then
    echo "  gone           db instance $id"
  else
    echo "  CHECK FAILED   db instance $id: $(echo "$out" | head -1)"; rc=1
  fi
done

count "replication instance" aws dms describe-replication-instances   --region "$REGION" --output text   --query "length(ReplicationInstances[?ReplicationInstanceIdentifier=='${NAME}'])"

count "replication task" aws dms describe-replication-tasks   --region "$REGION" --output text   --query "length(ReplicationTasks[?ReplicationTaskIdentifier=='${NAME}'])"

count "snapshots" aws rds describe-db-snapshots --region "$REGION"   --snapshot-type manual --output text   --query "length(DBSnapshots[?starts_with(DBInstanceIdentifier,'${NAME}')])"

count "lambda functions" aws lambda list-functions --region "$REGION"   --output text   --query "length(Functions[?starts_with(FunctionName,'${NAME}')])"

# Lambda leaves its VPC network interfaces behind for a while after the
# function goes, and they hold the security group open. Nothing is charged
# for either, but "destroyed" means the account is back to empty.
count "security groups" aws ec2 describe-security-groups --region "$REGION"   --output text   --query "length(SecurityGroups[?starts_with(GroupName,'${NAME}')])"

echo
[ "$rc" -eq 0 ] && echo "Teardown verified." || { echo "TEARDOWN INCOMPLETE"; exit 1; }
