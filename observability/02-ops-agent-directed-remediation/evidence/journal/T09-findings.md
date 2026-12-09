# T08-T09 investigation, findings and gaps

Task: obs02-data-disk-high is ALARM  status=IN_PROGRESS

The agent was woken by the alarm with no human in the path. It reached the
cause by correlating CloudTrail against the disk metric, and it declared
what it could not confirm rather than asserting it.

## [investigation_gap] NVMe device to EBS volume mapping not confirmed

SSM output shows `/data` is backed by `/dev/nvme2n1`. The EBS attachments are `vol-054c525c5d5cf1257` (obs02-data-managed) on `/dev/xvdb` and `vol-0e6ebce150fb9c08e` (obs02-data-unmanaged) on `/dev/xvdc`. NVMe device names are not guaranteed to follow attachment order. The match between nvme2n1 and the managed volume is inferred from the tags but has not been confirmed against the NVMe serial or volume ID.

## [investigation_gap] NVMe device to EBS volume mapping not confirmed

/data (nvme2n1) is most likely vol-054c525c5d5cf1257 (obs02-data-managed, 8 GiB gp3, tagged ops-agent-managed=true), but the device-to-volume mapping was not verified.

## [investigation_gap] No application logs for the incident window

The last event in /aws/otel/obs02 is from ~03:48Z, and CloudWatch Omni has no log records between 17:30Z and 19:15Z. As a result, application impact from the full /data volume could not be assessed.

## [finding] 19:10 EventBridge/IAM forwarding changes

At 2026-12-09T19:10:11Z, IAM role obs02-forward-to-hub (with inline policy put-events-to-hub) and an EventBridge rule with targets were created. These changes forward events to a hub.

## [finding] SSM "T07 fill managed volume" command filled /data

CloudTrail SSM SendCommand at 2026-12-09T18:22:00Z (AWS-RunShellScript, commandId 1ab93b0f-a0d6-4286-931b-89815a21be87, comment "T07 fill managed volume") by OrganizationAccountAccessRole/fill from ***.***.**.** targeting i-0a4e4b35c8182e1f5. /data went from 1.10% (93.6 MB) to 89.99% (7.67 of 8.52 GB) between 18:21 and 18:23Z and has stayed flat since (not still growing; ~853 MB free). Appears to be an intentional lab test (T07).

## [finding] SSM "T07 fill managed volume" command filled /data

CloudTrail shows ssm:SendCommand at 2026-12-09T18:22:00Z from arn:aws:sts::************:assumed-role/OrganizationAccountAccessRole/fill (session created 18:21:57, no MFA, Boto3 on Windows, source IP ***.***.**.**). It targeted i-0a4e4b35c8182e1f5 with document AWS-RunShellScript and comment "T07 fill managed volume". Parameters are hidden. The command time matches the exact minute /data went from 94 MB to 7.04 GB (18:22) and then 7.67 GB (18:23). No other change events were found between 18:05 and 18:30.

## [symptom] /data disk usage above 85%

CWAgent disk_used_percent for /data (xfs, device nvme2n1) on i-0a4e4b35c8182e1f5 (obs02-app) went from 1.1% to 82.6% at 18:22 UTC and to 90.0% at 18:23, then stayed flat. That is ~94 MB → 7.67 GB used of 8.52 GB. Alarm obs02-data-disk-high (threshold 85%, 1×60s, no actions configured) went OK → ALARM at 18:25:46, ALARM → OK at 19:12:01 and OK → ALARM at 19:12:30.

## [symptom] /data disk usage above 85%

CloudWatch alarm obs02-data-disk-high (arn:aws:cloudwatch:us-east-1:************:alarm:obs02-data-disk-high) entered ALARM at 2026-12-09T19:12:30Z. CWAgent disk_used_percent for InstanceId i-0a4e4b35c8182e1f5, path /data, fstype xfs averaged 89.99% at 19:10 against an 85% threshold. The alarm has no actions configured. Its description says the remediation is to grow the volume.
