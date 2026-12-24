terraform {
  required_version = ">= 1.9"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = {
      lab     = "obs-03"
      expires = var.expires
    }
  }
}

variable "region" {
  type    = string
  default = "us-east-1"
}
variable "name_prefix" {
  type    = string
  default = "obs03"
}
variable "expires" { type = string }
variable "spoke_account_id" { type = string }

variable "jira_site" {
  description = "Atlassian site host, e.g. example.atlassian.net"
  type        = string
}
variable "jira_project" {
  type    = string
  default = "OPS"
}
variable "jira_secret_arn" {
  description = "Secrets Manager ARN holding {\"email\":..,\"token\":..}. Never the token itself."
  type        = string
}
variable "teams_secret_arn" {
  description = "Secrets Manager ARN holding {\"url\":..}. Empty skips Teams."
  type        = string
  default     = ""
}
variable "managed_volume_id" { type = string }
variable "instance_id" { type = string }
variable "alarm_name" {
  type    = string
  default = "obs03-data-disk-high"
}
variable "grow_by_gib" {
  description = "Headroom added to the volume's CURRENT size. Not a target: an absolute target makes the second incident a silent no-op."
  type        = string
  default     = "4"
}

data "aws_caller_identity" "current" {}

locals {
  starter_role = "arn:aws:iam::${var.spoke_account_id}:role/${var.name_prefix}-automation-starter"
  automation_role = "arn:aws:iam::${var.spoke_account_id}:role/${var.name_prefix}-AutomationAssumeRole"
  runbook      = "${var.name_prefix}-extend-with-approval"
}

# ---------------------------------------------------------------- lambda

data "archive_file" "ticket" {
  type        = "zip"
  source_file = "${path.module}/lambda/ticket.py"
  output_path = "${path.module}/.build/ticket.zip"
}

resource "aws_iam_role" "ticket" {
  # Named, not generated: the spoke's starter role trusts this exact ARN and
  # the two states do not reference each other.
  name = "${var.name_prefix}-ticket"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ticket_logs" {
  role       = aws_iam_role.ticket.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "ticket" {
  name = "read-credentials-and-reach-the-spoke"
  role = aws_iam_role.ticket.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Sid      = "ReadCredentialsByArn"
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = compact([var.jira_secret_arn, var.teams_secret_arn])
      },
      {
        Sid      = "AssumeTheStarterRole"
        Effect   = "Allow"
        Action   = ["sts:AssumeRole"]
        Resource = local.starter_role
      },
    ])
  })
}

resource "aws_lambda_function" "ticket" {
  function_name    = "${var.name_prefix}-ticket"
  role             = aws_iam_role.ticket.arn
  handler          = "ticket.lambda_handler"
  runtime          = "python3.12"
  timeout          = 60
  filename         = data.archive_file.ticket.output_path
  source_code_hash = data.archive_file.ticket.output_base64sha256

  environment {
    variables = {
      JIRA_SITE           = var.jira_site
      JIRA_PROJECT        = var.jira_project
      JIRA_SECRET_ARN     = var.jira_secret_arn
      TEAMS_SECRET_ARN    = var.teams_secret_arn
      SPOKE_ROLE_ARN      = local.starter_role
      RUNBOOK_NAME        = local.runbook
      AUTOMATION_ROLE_ARN = local.automation_role
      MANAGED_VOLUME_ID   = var.managed_volume_id
      INSTANCE_ID         = var.instance_id
      GROW_BY_GIB         = var.grow_by_gib
      ALARM_NAME          = var.alarm_name
    }
  }
}

# ---------------------------------------------------------------- routing
#
# The lab's actual subject. Two rules on the same bus, distinguished only by
# whether the alarm name is one this account already knows how to fix.

resource "aws_cloudwatch_event_rule" "known_fault" {
  name        = "${var.name_prefix}-route-known-fault"
  description = "A fault with a runbook goes to the runbook, at $0.002 a step"

  event_pattern = jsonencode({
    source        = ["aws.cloudwatch"]
    "detail-type" = ["CloudWatch Alarm State Change"]
    detail = {
      alarmName = [var.alarm_name]
      # OK as well as ALARM. The ticket is closed by the alarm recovering,
      # not by the runbook exiting: the run finishes in about 40 seconds and
      # the alarm needs a fresh datapoint, so anything that closes on the
      # run's status either closes too early or never closes at all.
      state = { value = ["ALARM", "OK"] }
    }
  })
}

resource "aws_cloudwatch_event_target" "known_fault" {
  rule = aws_cloudwatch_event_rule.known_fault.name
  arn  = aws_lambda_function.ticket.arn
}

resource "aws_lambda_permission" "known_fault" {
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.ticket.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.known_fault.arn
}

# The other half of the decision. anything-but is how "no rule matched" is
# said declaratively; EventBridge has no else.
#
# Disabled on purpose. Its one target is the agent at $30/hour, and lab 02's
# bill came from an escalation nobody meant to trigger. T20 enables it, runs
# once, and disables it again.
resource "aws_cloudwatch_event_rule" "unknown_fault" {
  name        = "${var.name_prefix}-route-unknown-fault"
  description = "Anything without a runbook escalates to the agent, at $30/hour"
  state       = "DISABLED"

  event_pattern = jsonencode({
    source        = ["aws.cloudwatch"]
    "detail-type" = ["CloudWatch Alarm State Change"]
    detail = {
      alarmName = [{ "anything-but" = [var.alarm_name] }]
      state     = { value = ["ALARM"] }
    }
  })
}

# Automation completion comes back to the same Lambda to close the ticket.
resource "aws_cloudwatch_event_rule" "automation_done" {
  name        = "${var.name_prefix}-automation-finished"
  description = "Runbook finished -> comment and close the Jira issue"

  event_pattern = jsonencode({
    source        = ["aws.ssm"]
    "detail-type" = ["EC2 Automation Execution Status-change Notification"]
    account       = [var.spoke_account_id]
    detail = {
      Status = ["Success", "Failed", "TimedOut", "Cancelled"]
    }
  })
}

resource "aws_cloudwatch_event_target" "automation_done" {
  rule = aws_cloudwatch_event_rule.automation_done.name
  arn  = aws_lambda_function.ticket.arn
}

resource "aws_lambda_permission" "automation_done" {
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.ticket.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.automation_done.arn
}

output "ticket_function" { value = aws_lambda_function.ticket.function_name }
output "ticket_role_arn" { value = aws_iam_role.ticket.arn }
output "known_fault_rule" { value = aws_cloudwatch_event_rule.known_fault.name }
output "unknown_fault_rule" { value = aws_cloudwatch_event_rule.unknown_fault.name }
