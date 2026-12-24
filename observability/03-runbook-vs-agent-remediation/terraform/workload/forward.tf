# Forward this account's disk alarm to the hub's event bus.
#
# CloudWatch alarm state changes are emitted onto the local default bus only.
# The agent space and its bridge live in the hub, so without this the alarm
# fires and nothing downstream ever hears it -- which is exactly the gap lab
# 01's report flagged: "spoke alarms need a rule per account".

variable "hub_account_id" {
  description = "Monitoring account that owns the agent space and the bridge."
  type        = string
}

resource "aws_cloudwatch_event_rule" "forward_alarm" {
  name        = "${var.name_prefix}-forward-alarm-to-hub"
  description = "Disk alarm state changes -> hub default bus"

  # Both ALARM and OK: recovery matters for T15, and the bridge decides what
  # to forward on. Filtering here would make the recovery test impossible.
  event_pattern = jsonencode({
    source        = ["aws.cloudwatch"]
    "detail-type" = ["CloudWatch Alarm State Change"]
    detail = {
      alarmName = [aws_cloudwatch_metric_alarm.disk.alarm_name]
    }
  })
}

resource "aws_iam_role" "forward" {
  name = "${var.name_prefix}-forward-to-hub"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "events.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "forward" {
  name = "put-events-to-hub"
  role = aws_iam_role.forward.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "events:PutEvents"
      Resource = "arn:aws:events:${var.region}:${var.hub_account_id}:event-bus/default"
    }]
  })
}

resource "aws_cloudwatch_event_target" "to_hub" {
  rule     = aws_cloudwatch_event_rule.forward_alarm.name
  arn      = "arn:aws:events:${var.region}:${var.hub_account_id}:event-bus/default"
  role_arn = aws_iam_role.forward.arn
}

# Forward the runbook's own completion too.
#
# Forwarding is per event type, not per account. The rule above carries
# CloudWatch alarm state changes to the hub and nothing else, so the
# Automation status-change event stayed here: the remediation finished, the
# alarm recovered, and the Jira issue sat open because the hub never heard
# that the run had ended.
resource "aws_cloudwatch_event_rule" "forward_automation" {
  name        = "${var.name_prefix}-forward-automation-to-hub"
  description = "Automation execution status changes -> hub default bus"

  event_pattern = jsonencode({
    source        = ["aws.ssm"]
    "detail-type" = ["EC2 Automation Execution Status-change Notification"]
    detail = {
      Status = ["Success", "Failed", "TimedOut", "Cancelled"]
    }
  })
}

resource "aws_cloudwatch_event_target" "automation_to_hub" {
  rule     = aws_cloudwatch_event_rule.forward_automation.name
  arn      = "arn:aws:events:${var.region}:${var.hub_account_id}:event-bus/default"
  role_arn = aws_iam_role.forward.arn
}

output "forward_rule_name" { value = aws_cloudwatch_event_rule.forward_alarm.name }
output "forward_automation_rule" { value = aws_cloudwatch_event_rule.forward_automation.name }
