# A fault with no runbook, so the routing rule has something to escalate.
#
# Memory, not disk. The point of branch B is a fault whose remedy is not
# already written down: there is no AWS-owned runbook that frees memory,
# because what to do about it depends on what is using it. That is the whole
# distinction the lab is drawing.
#
# The CloudWatch agent already publishes mem_used_percent on this instance,
# so nothing new is installed.

resource "aws_cloudwatch_metric_alarm" "memory" {
  alarm_name          = "${var.name_prefix}-memory-high"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "mem_used_percent"
  namespace           = "CWAgent"
  period              = 60
  statistic           = "Average"
  threshold           = var.memory_threshold
  treat_missing_data  = "notBreaching"

  dimensions = {
    InstanceId = aws_instance.app.id
  }

  alarm_description = "Memory above threshold. No runbook: escalate."
}

variable "memory_threshold" {
  description = "Set deliberately low to fire on demand; this fault exists to be escalated, not to be realistic."
  type        = number
  default     = 35
}

# Forwarded by name, like the disk alarm. The forward rule is per alarm rather
# than a wildcard so that adding an alarm is a deliberate act -- an account
# that forwards everything sends the agent faults nobody chose to escalate,
# at $30 an agent-hour.
resource "aws_cloudwatch_event_rule" "forward_memory" {
  name        = "${var.name_prefix}-forward-memory-to-hub"
  description = "Memory alarm state changes -> hub default bus"

  event_pattern = jsonencode({
    source        = ["aws.cloudwatch"]
    "detail-type" = ["CloudWatch Alarm State Change"]
    detail = {
      alarmName = [aws_cloudwatch_metric_alarm.memory.alarm_name]
    }
  })
}

resource "aws_cloudwatch_event_target" "memory_to_hub" {
  rule     = aws_cloudwatch_event_rule.forward_memory.name
  arn      = "arn:aws:events:${var.region}:${var.hub_account_id}:event-bus/default"
  role_arn = aws_iam_role.forward.arn
}

output "memory_alarm_name" { value = aws_cloudwatch_metric_alarm.memory.alarm_name }
