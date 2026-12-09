# Teardown, 2026-12-09

Done in this order so the organization guardrail was restored before anything
else, rather than left weakened while a long destroy ran.

## 1. SCP exemption reverted, first

`CostGuardrail-DenyExpensive` (p-yd6z0ky3) had been amended during the lab so
`DenyVolumeResize` carried `StringNotEquals aws:ResourceTag/ops-agent-managed`.
The condition is removed; the statement is an unconditional deny again.

Verified rather than assumed -- the policy simulator now returns
`explicitDeny` for `ec2:ModifyVolume` on the volume that was previously
exempt.

## 2. Workload destroyed

18 resources: the instance, both data volumes, their attachments, the alarm,
the security group, the instance profile and roles, the spoke EventBridge rule
and its cross-account target.

The two IAM policies added mid-lab went with it, so the elevated role is back
to lab 01's `ScopedDirectedActions` alone:

  obs02-snapshot-before-resize   ec2:CreateSnapshot + describes
  obs02-extend-filesystem        ssm:SendCommand + reads

That matters. Those grants were added to get the remediation through, and
leaving them behind would quietly widen what the agent can do in that account
long after the lab ended.

## 3. Hub bridge destroyed, agent space kept

8 resources: the bridge Lambda, its role and policies, the EventBridge rule
and target, and the event bus policy that let the spoke publish.

The agent space is deliberately retained. It holds both investigations and the
full mitigation record, and it costs nothing at rest -- the meter runs only
while the agent works. Lab 01 destroyed its space with a `--yes` teardown and
lost five investigations, which is why lab 02 needed a new one.

## 4. Kept on purpose

| | |
|---|---|
| `snap-03b0f2fdb491841d7` | the only way back to the 8 GiB layout. Its own tag says it expires 2026-12-10; delete it once the write-up is settled |
| `obs02-remediation-space` | 2 investigations and the mitigation plan |
| `obs02/opsagent-webhook-key` | Secrets Manager; delete with the space |
| `obs02/datadog-api-key` | Secrets Manager; still valid, rotate or delete |

## Final state, verified

    spoke   instances 0   volumes 0   alarms 0   rules 0
            elevated role policies: ScopedDirectedActions only
    hub     rules 0   lambdas none
            agent space present, 2 investigations retained
    org     DenyVolumeResize unconditional

## Not done

Terraform state for the workload still recorded `data_volume_gb = 8` while the
live volume was 12 GiB. Destroy does not care about that mismatch, so it was
not reconciled. Anyone re-running this lab should set the variable to the
grown size first, or the next apply will try to shrink a volume EBS will not
shrink. The agent flagged the same thing in its own follow-ups.
