# Ops Agent emits to the default bus with source "aws.aidevops". Detail-types
# are human-readable strings with spaces, not CamelCase.
resource "aws_cloudwatch_event_rule" "investigation_completed" {
  name        = "ops-agent-investigation-completed"
  description = "Fan investigation outcomes out to DLQ re-drive validation"

  event_pattern = jsonencode({
    source      = ["aws.aidevops"]
    detail-type = ["Investigation Completed", "Mitigation Completed"]
  })
}

resource "aws_cloudwatch_event_target" "dlq_validator" {
  rule = aws_cloudwatch_event_rule.investigation_completed.name
  arn  = aws_lambda_function.dlq_validator.arn

  # Never silently drop an operational event.
  dead_letter_config {
    arn = aws_sqs_queue.eventbridge_dlq.arn
  }

  retry_policy {
    maximum_event_age_in_seconds = 3600
    maximum_retry_attempts       = 2
  }
}

resource "aws_sqs_queue" "eventbridge_dlq" {
  name                      = "ops-agent-events-dlq"
  message_retention_seconds = 1209600
  sqs_managed_sse_enabled   = true
}

resource "aws_lambda_permission" "events" {
  statement_id  = "AllowEventBridge"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.dlq_validator.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.investigation_completed.arn
}

data "archive_file" "dlq_validator" {
  type        = "zip"
  source_file = "${path.module}/../../lambda/dlq_redrive_validator.py"
  output_path = "${path.module}/.build/dlq_redrive_validator.zip"
}

resource "aws_lambda_function" "dlq_validator" {
  function_name    = "ops-agent-dlq-redrive-validator"
  role             = aws_iam_role.dlq_validator.arn
  handler          = "dlq_redrive_validator.handler"
  runtime          = "python3.12"
  timeout          = 60
  filename         = data.archive_file.dlq_validator.output_path
  source_code_hash = data.archive_file.dlq_validator.output_base64sha256

  environment {
    variables = {
      AGENT_SPACE_ID  = awscc_devopsagent_agent_space.this.agent_space_id
      MANAGED_TAG_KEY = var.ops_agent_managed_tag_key
      DRY_RUN         = "true" # flip only once you trust the validations
    }
  }
}

resource "aws_iam_role" "dlq_validator" {
  name = "ops-agent-dlq-redrive-validator"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "dlq_validator" {
  name = "validate-and-redrive"
  role = aws_iam_role.dlq_validator.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "arn:aws:logs:${var.region}:${local.account_id}:*"
      },
      {
        # The event carries only a summary_record_id; the findings come from
        # the journal.
        Effect   = "Allow"
        Action   = ["aidevops:ListJournalRecords", "aidevops:GetAssociation"]
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = ["sqs:GetQueueAttributes", "sqs:ListQueues", "sqs:StartMessageMoveTask"]
        Resource = "arn:aws:sqs:${var.region}:${local.account_id}:*-dlq"
      },
    ]
  })
}
