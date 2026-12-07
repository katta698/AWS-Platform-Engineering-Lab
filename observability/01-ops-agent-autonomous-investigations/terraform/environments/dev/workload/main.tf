terraform {
  required_version = ">= 1.9"
  required_providers {
    aws     = { source = "hashicorp/aws", version = "~> 6.0" }
    archive = { source = "hashicorp/archive", version = "~> 2.0" }
  }
}

# Deploys into the spoke account when spoke_account_id is set, so the broken
# workload lives somewhere the agent has to reach cross-account. A null
# role_arn skips the assume entirely and uses the current credentials.
provider "aws" {
  region = var.region

  assume_role {
    role_arn = var.spoke_account_id == "" ? null : "arn:aws:iam::${var.spoke_account_id}:role/${var.spoke_assume_role_name}"
  }

  default_tags {
    tags = {
      # Everything here is disposable. The teardown script and the cost
      # report both key off this tag.
      poc                = "ops-agent"
      ops-agent-managed  = "true"
      expires            = var.expires
    }
  }
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "spoke_account_id" {
  description = <<-EOT
    Account to deploy the throwaway workload into. Use a spoke, not the hub -
    a broken Lambda in the same account as the agent space only proves the
    single-account case. Empty deploys with current credentials.
  EOT
  type        = string
  default     = ""
}

variable "spoke_assume_role_name" {
  description = "Role assumed in the spoke. Created by Organizations for member accounts."
  type        = string
  default     = "OrganizationAccountAccessRole"
}

variable "expires" {
  description = "ISO date. Nothing here should outlive the PoC."
  type        = string
}

variable "name_prefix" {
  type    = string
  default = "opsagent-poc"
}

data "aws_caller_identity" "me" {}

# Default VPC on purpose: no NAT gateway, so no $32/month surprise and no
# egress charges through a managed device.
data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

# ------------------------------------------------------------------ storage

resource "aws_s3_bucket" "data" {
  bucket        = "${var.name_prefix}-${data.aws_caller_identity.me.account_id}"
  force_destroy = true # disposable; teardown must not need manual emptying
}

resource "aws_s3_bucket_public_access_block" "data" {
  bucket                  = aws_s3_bucket.data.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Deliberately unpartitioned: flat keys are what makes the scan expensive and
# gives the FinOps skill something real to find.
resource "aws_s3_object" "rows" {
  count   = 12
  bucket  = aws_s3_bucket.data.id
  key     = "events/part-${count.index}.json"
  content = jsonencode([for i in range(500) : { id = i, batch = count.index, value = i * 7 }])
}

# ------------------------------------------------------------------- queues

resource "aws_sqs_queue" "dlq" {
  # The elevated policy only permits PurgeQueue on names ending -dlq.
  name                      = "${var.name_prefix}-worker-dlq"
  message_retention_seconds = 1209600
  sqs_managed_sse_enabled   = true
}

resource "aws_sqs_queue" "main" {
  name                    = "${var.name_prefix}-worker"
  sqs_managed_sse_enabled = true

  # Must be >= the Lambda timeout (60s) or CreateEventSourceMapping is
  # rejected. AWS recommends 6x in production; 90s is used here so poison
  # pills reach the DLQ in ~3 minutes instead of ~12 and the demo stays
  # watchable. Raise it for anything real.
  visibility_timeout_seconds = 90

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dlq.arn
    maxReceiveCount     = 2 # low, so poison pills reach the DLQ quickly
  })
}

resource "aws_sqs_queue_redrive_allow_policy" "dlq" {
  queue_url = aws_sqs_queue.dlq.id

  # The validator Lambda refuses to re-drive a DLQ without this - it is how
  # the source queue is discovered.
  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.main.arn]
  })
}

# ------------------------------------------------------------------- table

# Provisioned at 1/1 rather than on-demand: throttling is the behaviour we
# want to demonstrate, and 1 unit costs well under a dollar a month.
resource "aws_dynamodb_table" "hot" {
  name           = "${var.name_prefix}-orders"
  billing_mode   = "PROVISIONED"
  read_capacity  = 1
  write_capacity = 1
  hash_key       = "pk"
  range_key      = "sk"

  attribute {
    name = "pk"
    type = "S"
  }

  attribute {
    name = "sk"
    type = "S"
  }
}

# ------------------------------------------------------------------ compute

data "archive_file" "scanner" {
  type        = "zip"
  source_file = "${path.module}/scanner.py"
  output_path = "${path.module}/.build/scanner.zip"
}

resource "aws_lambda_function" "scanner" {
  function_name = "${var.name_prefix}-scanner"
  role          = aws_iam_role.scanner.arn
  handler       = "scanner.handler"
  runtime       = "python3.12"

  # Deliberately tight. The fault injector pushes it to the edge so the
  # right-sizing skill has a real memory signal to read.
  memory_size = 256
  timeout     = 60

  filename         = data.archive_file.scanner.output_path
  source_code_hash = data.archive_file.scanner.output_base64sha256

  environment {
    variables = {
      BUCKET = aws_s3_bucket.data.id
      TABLE  = aws_dynamodb_table.hot.name
    }
  }
}

resource "aws_cloudwatch_log_group" "scanner" {
  name = "/aws/lambda/${aws_lambda_function.scanner.function_name}"
  # Short retention: log ingestion is the one line item that can surprise you.
  retention_in_days = 1
}

resource "aws_iam_role" "scanner" {
  name = "${var.name_prefix}-scanner"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "scanner" {
  name = "scan"
  role = aws_iam_role.scanner.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "arn:aws:logs:${var.region}:${data.aws_caller_identity.me.account_id}:*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:ListBucket"]
        Resource = [aws_s3_bucket.data.arn, "${aws_s3_bucket.data.arn}/*"]
      },
      {
        Effect   = "Allow"
        Action   = ["dynamodb:PutItem", "dynamodb:Query"]
        Resource = aws_dynamodb_table.hot.arn
      },
    ]
  })
}

# Consumer for the main queue. Fails on poison pills by design so messages
# land in the DLQ.
resource "aws_lambda_event_source_mapping" "worker" {
  event_source_arn = aws_sqs_queue.main.arn
  function_name    = aws_lambda_function.scanner.arn
  batch_size       = 1
}

resource "aws_iam_role_policy" "scanner_sqs" {
  name = "consume"
  role = aws_iam_role.scanner.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"]
      Resource = aws_sqs_queue.main.arn
    }]
  })
}

# ---------------------------------------------------------------------- EC2

data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
}

# t3.micro, no Elastic IP, default subnet. The Owner tag is what the fault
# injector strips to exercise the tagging-compliance skill.
resource "aws_instance" "app" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = "t3.micro"
  subnet_id              = data.aws_subnets.default.ids[0]
  vpc_security_group_ids = [aws_security_group.app.id]
  iam_instance_profile   = aws_iam_instance_profile.app.name

  metadata_options {
    http_tokens = "required" # IMDSv2 only
  }

  tags = {
    Name  = "${var.name_prefix}-app"
    Owner = "platform-engineering"
  }
}

# No ingress at all. Access is via SSM Session Manager if needed.
resource "aws_security_group" "app" {
  name        = "${var.name_prefix}-app"
  description = "Egress only; no inbound. SSM provides access."
  vpc_id      = data.aws_vpc.default.id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_iam_role" "app" {
  name = "${var.name_prefix}-app"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "app_ssm" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Lets the agent read memory and disk, which EC2 does not publish natively.
resource "aws_iam_role_policy_attachment" "app_cw" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

resource "aws_iam_instance_profile" "app" {
  name = "${var.name_prefix}-app"
  role = aws_iam_role.app.name
}

# -------------------------------------------------------------------- alarm

# A CloudWatch alarm gives Ops Agent something to investigate without waiting
# for a Datadog monitor to fire.
resource "aws_cloudwatch_metric_alarm" "dlq_depth" {
  alarm_name          = "${var.name_prefix}-dlq-not-empty"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  threshold           = 0
  period              = 60
  statistic           = "Maximum"
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  treat_missing_data  = "notBreaching"

  dimensions = {
    QueueName = aws_sqs_queue.dlq.name
  }
}

# ------------------------------------------------------------------ outputs

# inject_fault.py reads these with `terraform output -json`.
output "region" { value = var.region }
output "bucket" { value = aws_s3_bucket.data.id }
output "scanner_function" { value = aws_lambda_function.scanner.function_name }
output "queue_url" { value = aws_sqs_queue.main.id }
output "dlq_url" { value = aws_sqs_queue.dlq.id }
output "dlq_arn" { value = aws_sqs_queue.dlq.arn }
output "table_name" { value = aws_dynamodb_table.hot.name }
output "instance_id" { value = aws_instance.app.id }
output "alarm_name" { value = aws_cloudwatch_metric_alarm.dlq_depth.alarm_name }
