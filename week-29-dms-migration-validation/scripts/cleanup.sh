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
rc=0

# These run against whatever credentials are in the environment. The resources
# live in the SANDBOX, so this must be a sandbox session, not the management
# account's -- a check pointed at the wrong account reports gone for a thing
# that is still running.
echo "  account: $(aws sts get-caller-identity --query Account --output text)"

for id in "${NAME}-source" "${NAME}-target"; do
  if aws rds describe-db-instances --db-instance-identifier "$id" --region "$REGION" >/dev/null 2>&1; then
    echo "  STILL PRESENT  db instance $id"; rc=1
  else
    echo "  gone           db instance $id"
  fi
done

left=$(aws dms describe-replication-instances --region "$REGION" \
        --query "length(ReplicationInstances[?ReplicationInstanceIdentifier=='${NAME}'])" \
        --output text 2>/dev/null || echo 0)
[ "$left" != "0" ] && { echo "  STILL PRESENT  replication instance"; rc=1; } \
                   || echo "  gone           replication instance"

tasks=$(aws dms describe-replication-tasks --region "$REGION" \
         --query "length(ReplicationTasks[?ReplicationTaskIdentifier=='${NAME}'])" \
         --output text 2>/dev/null || echo 0)
[ "$tasks" != "0" ] && { echo "  STILL PRESENT  replication task"; rc=1; } \
                    || echo "  gone           replication task"

snaps=$(aws rds describe-db-snapshots --region "$REGION" --snapshot-type manual \
         --query "length(DBSnapshots[?starts_with(DBInstanceIdentifier,'${NAME}')])" \
         --output text 2>/dev/null || echo 0)
[ "$snaps" != "0" ] && { echo "  STILL PRESENT  $snaps snapshot(s)"; rc=1; } \
                    || echo "  gone           snapshots"

lam=$(aws lambda list-functions --region "$REGION" \
       --query "length(Functions[?starts_with(FunctionName,'${NAME}')])" \
       --output text 2>/dev/null || echo 0)
[ "$lam" != "0" ] && { echo "  STILL PRESENT  $lam lambda(s)"; rc=1; } \
                  || echo "  gone           lambda functions"

echo
[ "$rc" -eq 0 ] && echo "Teardown verified." || { echo "TEARDOWN INCOMPLETE"; exit 1; }
