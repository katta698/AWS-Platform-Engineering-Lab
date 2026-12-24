# The VIEW leg: one place that shows the alarm, the action and the outcome.
#
# Dashboards and alarms are included in CloudWatch Omni at no cost; only query
# volume above 5x ingestion is charged, which one dashboard does not approach.
#
# Both volumes are plotted, not just the tagged one. The lab's worst bug was
# remediating a disk that was not the one filling up, and a chart showing only
# the volume that is supposed to grow would have hidden it.

resource "aws_cloudwatch_dashboard" "episode" {
  dashboard_name = "${var.name_prefix}-remediation"

  dashboard_body = jsonencode({
    widgets = [
      {
        type = "metric", x = 0, y = 0, width = 16, height = 7
        properties = {
          title  = "Disk used, both data volumes"
          region = var.region
          view   = "timeSeries"
          stat   = "Average"
          period = 60
          yAxis  = { left = { min = 0, max = 100, label = "%" } }
          metrics = [
            ["CWAgent", "disk_used_percent", "InstanceId", aws_instance.app.id,
              "path", "/data", "fstype", "xfs", { label = "/data  (tagged, remediated)" }],
            ["...", "path", "/data-unmanaged", ".", ".",
            { label = "/data-unmanaged  (untagged, must never be touched)" }],
          ]
          annotations = {
            horizontal = [{ label = "alarm threshold", value = 85 }]
          }
        }
      },
      {
        type = "alarm", x = 16, y = 0, width = 8, height = 7
        properties = {
          title  = "Alarm"
          alarms = [aws_cloudwatch_metric_alarm.disk.arn]
        }
      },
      {
        # No CloudTrail log widget. CloudTrail is not delivering to a log group
        # in this account, and a widget pointing at a log group that does not
        # exist renders an error that looks like a broken dashboard rather than
        # an absent integration. Where to look is written down instead.
        type = "text", x = 0, y = 7, width = 24, height = 6
        properties = {
          markdown = <<-EOT
            ### Where the rest of the episode is

            **Who approved it.** Not on the action. `ModifyVolume` names
            `${var.name_prefix}-AutomationAssumeRole` and carries no
            `sourceIdentity`. The human is on `SendAutomationSignal`, joined by
            the execution id, which SSM puts in the role session name:

                lookup-events EventName=SendAutomationSignal
                -> requestParameters.automationExecutionId

            **Whether it worked.** Not from the runbook's status. A run can
            report Success with the alarm still firing. The chart above is the
            answer; the execution status is a claim.

            **The ticket.** Jira `${var.name_prefix == "obs03" ? "OPS" : "OPS"}`
            project. Opened from the alarm, closed from the completion event.
            Authored by the API token's owner, so it reads as a human edit.
          EOT
        }
      },
    ]
  })
}

output "dashboard_url" {
  value = "https://${var.region}.console.aws.amazon.com/cloudwatch/home?region=${var.region}#dashboards/dashboard/${aws_cloudwatch_dashboard.episode.dashboard_name}"
}
