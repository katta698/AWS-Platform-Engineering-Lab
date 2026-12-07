#!/usr/bin/env bash
# Destroy everything the PoC created, in dependency order, and prove it.
#
#   ./scripts/teardown.sh            # prompts before destroying
#   ./scripts/teardown.sh --yes      # no prompts
#
# Order matters: associations reference spoke roles, so the hub comes down
# before the StackSet.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REGION="${REGION:-us-east-1}"
STACKSET_NAME="${STACKSET_NAME:-ops-agent-spoke-roles}"
AUTO_APPROVE=""
[ "${1:-}" = "--yes" ] && AUTO_APPROVE="-auto-approve"

say() { printf '\n== %s\n' "$1"; }

# Restore the Owner tag first - otherwise the EC2 instance is destroyed with
# the fault still applied and the restore file is orphaned.
say "restoring the injected tagging fault"
python "${ROOT}/scripts/inject_fault.py" --restore 2>/dev/null || echo "   (nothing to restore)"

say "destroying the PoC workload"
if [ -d "${ROOT}/terraform/poc-workload/.terraform" ]; then
  terraform -chdir="${ROOT}/terraform/poc-workload" destroy ${AUTO_APPROVE} -no-color
else
  echo "   (not initialised, skipping)"
fi

# This removes the agent space and every association, skill, custom agent and
# trigger with it. Investigation history goes too.
say "destroying the monitoring hub (agent space, associations, skills)"
if [ -d "${ROOT}/terraform/monitoring-hub/.terraform" ]; then
  terraform -chdir="${ROOT}/terraform/monitoring-hub" destroy ${AUTO_APPROVE} -no-color
else
  echo "   (not initialised, skipping)"
fi

say "removing the spoke StackSet"
if aws cloudformation describe-stack-set --stack-set-name "$STACKSET_NAME" \
     --region "$REGION" >/dev/null 2>&1; then
  OU_IDS="${OU_IDS:-}"
  if [ -n "$OU_IDS" ]; then
    aws cloudformation delete-stack-instances \
      --stack-set-name "$STACKSET_NAME" \
      --deployment-targets "OrganizationalUnitIds=${OU_IDS}" \
      --regions "$REGION" --no-retain-stacks --region "$REGION"
    echo "   waiting for stack instances to delete..."
    sleep 60
  else
    echo "   set OU_IDS to delete stack instances, e.g. OU_IDS=ou-aaaa-bbbbbbbb"
  fi
  aws cloudformation delete-stack-set --stack-set-name "$STACKSET_NAME" \
    --region "$REGION" 2>/dev/null || echo "   (instances may still be deleting; re-run)"
else
  echo "   (no StackSet named ${STACKSET_NAME})"
fi

# Verification, not assertion. Anything listed here is still costing money.
say "verifying nothing is left"
echo "-- agent spaces --"
aws devops-agent list-agent-spaces --region "$REGION" \
  --query 'agentSpaces[].name' --output text 2>/dev/null || echo "   none"

echo "-- resources still tagged poc=ops-agent --"
aws resourcegroupstaggingapi get-resources \
  --tag-filters Key=poc,Values=ops-agent \
  --region "$REGION" \
  --query 'ResourceTagMappingList[].ResourceARN' --output text 2>/dev/null || echo "   none"

echo "-- running EC2 instances --"
aws ec2 describe-instances --region "$REGION" \
  --filters Name=instance-state-name,Values=running,pending \
  --query 'Reservations[].Instances[].InstanceId' --output text 2>/dev/null || echo "   none"

say "done"
cat <<'NOTE'
Evidence in poc_evidence/ is kept deliberately - it is the output of the PoC.
Delete it yourself when you no longer need it.

Charges can still appear for up to 24 hours for usage already incurred. Check
Cost Explorer tomorrow, filtered to the tag poc=ops-agent, to confirm $0.
NOTE
