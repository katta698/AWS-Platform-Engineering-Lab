# Alarm -> agent bridge.
#
# The alarm lives in the spoke, the agent space in the hub. Lab 01's rule sat
# in the hub and could only ever see hub alarms, which is why its own report
# says "spoke alarms need a rule per account". Rather than deploy a Lambda per
# account, the spoke forwards alarm state changes onto this hub bus and the
# single bridge below handles all of them.

variable "webhook_url" {
  description = "Agent space webhook (hmac type). The secret lives in Secrets Manager."
  type        = string
}

variable "webhook_secret_id" {
  description = "Secrets Manager id holding the webhook signing secret."
  type        = string
  default     = "obs02/opsagent-webhook-key"
}

# ---------------------------------------------------------------- bus policy
# Let the spoke put events on the hub's default bus. Scoped to the one account.

resource "aws_cloudwatch_event_bus_policy" "allow_spokes" {
  event_bus_name = "default"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowSpokeAlarmForwarding"
      Effect    = "Allow"
      Principal = { AWS = [for a in var.workload_account_ids : "arn:aws:iam::${a}:root"] }
      Action    = "events:PutEvents"
      Resource  = "arn:aws:events:${var.region}:${data.aws_caller_identity.current.account_id}:event-bus/default"
    }]
  })
}

# ---------------------------------------------------------------- lambda

data "archive_file" "bridge" {
  type        = "zip"
  source_file = "${path.module}/lambda/alarm_to_agent.py"
  output_path = "${path.module}/.build/alarm_to_agent.zip"
}

resource "aws_iam_role" "bridge" {
  name = "obs02-alarm-bridge"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "bridge_logs" {
  role       = aws_iam_role.bridge.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# Read exactly one secret, not every secret in the account.
resource "aws_iam_role_policy" "bridge_secret" {
  name = "read-webhook-secret"
  role = aws_iam_role.bridge.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue"]
      Resource = "arn:aws:secretsmanager:${var.region}:${data.aws_caller_identity.current.account_id}:secret:${var.webhook_secret_id}-*"
    }]
  })
}

resource "aws_lambda_function" "bridge" {
  function_name    = "obs02-alarm-to-agent"
  role             = aws_iam_role.bridge.arn
  handler          = "alarm_to_agent.handler"
  runtime          = "python3.12"
  filename         = data.archive_file.bridge.output_path
  source_code_hash = data.archive_file.bridge.output_base64sha256
  timeout          = 30

  environment {
    variables = {
      WEBHOOK_URL       = var.webhook_url
      WEBHOOK_SECRET_ID = var.webhook_secret_id # id, never the secret itself
      ONLY_ALARM        = "true"
    }
  }
}

# ---------------------------------------------------------------- rule
#
# Starts DISABLED. At $30/agent-hour a flapping alarm is a bill, so the rule is
# only enabled for the moment of the test.

resource "aws_cloudwatch_event_rule" "alarm" {
  name           = "obs02-alarm-to-agent"
  event_bus_name = "default"
  state          = "DISABLED"
  description    = "Spoke disk alarm -> Ops Agent. Enable only during a test."

  event_pattern = jsonencode({
    source        = ["aws.cloudwatch"]
    "detail-type" = ["CloudWatch Alarm State Change"]
    detail = {
      alarmName = ["obs02-data-disk-high"]
      state     = { value = ["ALARM"] }
    }
  })
}

resource "aws_cloudwatch_event_target" "bridge" {
  rule           = aws_cloudwatch_event_rule.alarm.name
  event_bus_name = "default"
  arn            = aws_lambda_function.bridge.arn
}

resource "aws_lambda_permission" "events" {
  statement_id  = "AllowExecutionFromEventBridge"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.bridge.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.alarm.arn
}

output "bridge_function_name" { value = aws_lambda_function.bridge.function_name }
output "bridge_rule_name" { value = aws_cloudwatch_event_rule.alarm.name }
