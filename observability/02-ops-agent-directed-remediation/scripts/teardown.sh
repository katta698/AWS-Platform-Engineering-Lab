#!/usr/bin/env bash
# Deliberately has no --yes. Lab 01 lost an agent space, five investigations
# and the whole workload to an auto-approved destroy that outran an interrupt.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "Pre-cleanup gate: confirm docs/test-plan.md has a status for every test"
echo "and that every listed screenshot exists. Ctrl-C now if not."
read -r -p "Type 'checked' to continue: " ok
[ "$ok" = "checked" ] || { echo "aborted"; exit 1; }

terraform -chdir="${ROOT}/terraform/workload" destroy -no-color
echo
echo "Still to remove by hand:"
echo "  - the agent space (hub)"
echo "  - CloudWatch log group /aws/otel/obs02 and CWAgent custom metrics"
echo "  - any snapshot created by the volume resize"
echo "  - the Datadog host (it will age out, but check the host count)"
echo "Confirm in Cost Explorer in 48h, once figures have settled."
