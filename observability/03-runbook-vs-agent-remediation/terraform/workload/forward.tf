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

output "forward_rule_name" { value = aws_cloudwatch_event_rule.forward_alarm.name }
