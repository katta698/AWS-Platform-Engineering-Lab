# Branch B: the escalation path.
#
# There is no native EventBridge target for an agent space, so a Lambda has to
# translate the alarm into a signed webhook call. Carried over from lab 02,
# which reads the signing secret from Secrets Manager; lab 01's version kept
# it in an environment variable and that function is still deployed in this
# account with the key in plain text.
#
# Nothing here is enabled by default. Its one target costs $30 an agent-hour.

variable "agent_webhook_url" {
  description = "Agent space webhook, hmac type. Not a secret, but not public either."
  type        = string
  default     = ""
}

variable "agent_webhook_secret_id" {
  description = "Secrets Manager id holding the signing secret. The id, never the secret."
  type        = string
  default     = "obs02/opsagent-webhook-key"
}

locals {
  branch_b = var.agent_webhook_url != ""
}

data "archive_file" "bridge" {
  count       = local.branch_b ? 1 : 0
  type        = "zip"
  source_file = "${path.module}/lambda/alarm_to_agent.py"
  output_path = "${path.module}/.build/alarm_to_agent.zip"
}

resource "aws_iam_role" "bridge" {
  count = local.branch_b ? 1 : 0
  name  = "${var.name_prefix}-alarm-bridge"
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
  count      = local.branch_b ? 1 : 0
  role       = aws_iam_role.bridge[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "bridge_secret" {
  count = local.branch_b ? 1 : 0
  name  = "read-webhook-secret"
  role  = aws_iam_role.bridge[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      # One secret, by id. Not secretsmanager:* on "*".
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue"]
      Resource = "arn:aws:secretsmanager:${var.region}:${data.aws_caller_identity.current.account_id}:secret:${var.agent_webhook_secret_id}-*"
    }]
  })
}

resource "aws_lambda_function" "bridge" {
  count            = local.branch_b ? 1 : 0
  function_name    = "${var.name_prefix}-alarm-bridge"
  role             = aws_iam_role.bridge[0].arn
  handler          = "alarm_to_agent.handler"
  runtime          = "python3.12"
  timeout          = 30
  filename         = data.archive_file.bridge[0].output_path
  source_code_hash = data.archive_file.bridge[0].output_base64sha256

  environment {
    variables = {
      WEBHOOK_URL       = var.agent_webhook_url
      WEBHOOK_SECRET_ID = var.agent_webhook_secret_id # id, never the secret
      ONLY_ALARM        = "true"
    }
  }
}

resource "aws_cloudwatch_event_target" "unknown_fault" {
  count = local.branch_b ? 1 : 0
  rule  = aws_cloudwatch_event_rule.unknown_fault.name
  arn   = aws_lambda_function.bridge[0].arn
}

resource "aws_lambda_permission" "unknown_fault" {
  count         = local.branch_b ? 1 : 0
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.bridge[0].function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.unknown_fault.arn
}

output "bridge_function" {
  value = local.branch_b ? aws_lambda_function.bridge[0].function_name : "(branch B not deployed)"
}
