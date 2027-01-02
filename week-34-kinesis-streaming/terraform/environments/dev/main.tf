# Week 34 -- a pipeline that reports success while dropping records.
#
# Terraform builds the stream, the delivery stream, the transform and the
# catalogue. The transform's behaviour is switched at runtime by an environment
# variable so the same deployed function can be made to fail without a rebuild:
# the two measurements have to be the same code, or they measure two things.
#
# Firehose writes records its transform could not process into a
# processing-failed/ prefix in this same bucket, using a successful S3 put, and
# publishes no metric counting them. The alarm below watches for new objects
# under that prefix.
#
# Deployed in the sandbox member account. Kinesis Data Streams has no free
# tier: one provisioned shard bills $0.015/hour whether or not anything flows.

terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.47, < 7.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = ">= 2.4"
    }
  }

  cloud {
    organization = "Katta"

    workspaces {
      name = "week-34-dev"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Week    = "34"
      Lab     = "kinesis-streaming-silent-drop"
      Managed = "terraform"
    }
  }
}

data "aws_caller_identity" "current" {}

# ---------------------------------------------------------------------------
# The stream. One provisioned shard, not on-demand.
# ---------------------------------------------------------------------------

# Provisioned at one shard: 1 MB/s and 1,000 records/s for $0.015/hour. On-demand
# Standard bills $0.040/hour for the stream alone and buys elasticity this
# workload cannot use. On-demand Advantage bills a 25 MB/s regional floor.
#
# Retention is why the stream is here at all. Firehose keeps nothing, so a record
# it drops is gone; 24 hours of stream retention is what makes the drop
# recoverable by re-reading rather than terminal.
resource "aws_kinesis_stream" "events" {
  name             = "week34-events"
  retention_period = var.retention_hours

  stream_mode_details {
    stream_mode = "PROVISIONED"
  }

  shard_count = var.shard_count

  encryption_type = "KMS"
  kms_key_id      = "alias/aws/kinesis"
}

# ---------------------------------------------------------------------------
# The destination
# ---------------------------------------------------------------------------

resource "aws_s3_bucket" "lake" {
  bucket        = "week34-events-${data.aws_caller_identity.current.account_id}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "lake" {
  bucket                  = aws_s3_bucket.lake.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "lake" {
  bucket = aws_s3_bucket.lake.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Lab data has no reason to outlive the lab, and an un-expiring bucket of
# streamed events is how a lab account grows a permanent storage line.
resource "aws_s3_bucket_lifecycle_configuration" "lake" {
  bucket = aws_s3_bucket.lake.id

  rule {
    id     = "expire-lab-data"
    status = "Enabled"

    filter {}

    expiration {
      days = 7
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

# ---------------------------------------------------------------------------
# The transform
# ---------------------------------------------------------------------------

# scripts/build_package.sh stages src/transform into build/ first. A remote HCP
# run uploads only the root module directory, so a path above it never resolves.
data "archive_file" "transform" {
  type        = "zip"
  source_dir  = "${path.module}/build"
  output_path = "${path.module}/transform.zip"
}

# Declared rather than left implicit: a log group Lambda creates for itself has
# no expiry and bills forever after the lab is destroyed.
resource "aws_cloudwatch_log_group" "transform" {
  name              = "/aws/lambda/week34-transform"
  retention_in_days = 7
}

data "aws_iam_policy_document" "transform_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "transform" {
  name               = "week34-transform"
  assume_role_policy = data.aws_iam_policy_document.transform_assume.json
}

# The transform reads nothing and writes nothing but its own logs. Firehose
# hands it records and takes them back; it needs no access to the stream or the
# bucket, and giving it any would hide which component actually failed.
data "aws_iam_policy_document" "transform" {
  statement {
    sid       = "OwnLogsOnly"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.transform.arn}:*"]
  }
}

resource "aws_iam_role_policy" "transform" {
  name   = "own-logs-only"
  role   = aws_iam_role.transform.id
  policy = data.aws_iam_policy_document.transform.json
}

resource "aws_lambda_function" "transform" {
  function_name    = "week34-transform"
  role             = aws_iam_role.transform.arn
  handler          = "handler.handler"
  runtime          = "python3.13"
  filename         = data.archive_file.transform.output_path
  source_code_hash = data.archive_file.transform.output_base64sha256

  # Firehose allows up to 5 minutes; 60s is far past what this does and keeps a
  # hung invocation from being mistaken for the failure under test.
  timeout = 60

  environment {
    variables = {
      # "ok" transforms normally. "fail" marks every record ProcessingFailed.
      # Flipped in the console between the two measurements, so both readings
      # come from identical code.
      TRANSFORM_MODE = var.transform_mode
    }
  }

  depends_on = [aws_cloudwatch_log_group.transform]
}

# ---------------------------------------------------------------------------
# The delivery stream
# ---------------------------------------------------------------------------

resource "aws_cloudwatch_log_group" "firehose" {
  name              = "/aws/kinesisfirehose/week34"
  retention_in_days = 7
}

resource "aws_cloudwatch_log_stream" "firehose_s3" {
  name           = "S3Delivery"
  log_group_name = aws_cloudwatch_log_group.firehose.name
}

data "aws_iam_policy_document" "firehose_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["firehose.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "firehose" {
  name               = "week34-firehose"
  assume_role_policy = data.aws_iam_policy_document.firehose_assume.json
}

data "aws_iam_policy_document" "firehose" {
  statement {
    sid       = "ReadTheStream"
    actions   = ["kinesis:DescribeStream", "kinesis:GetShardIterator", "kinesis:GetRecords", "kinesis:ListShards"]
    resources = [aws_kinesis_stream.events.arn]
  }

  statement {
    sid       = "DecryptStreamRecords"
    actions   = ["kms:Decrypt"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["kinesis.${var.region}.amazonaws.com"]
    }
  }

  statement {
    sid       = "WriteTheBucket"
    actions   = ["s3:AbortMultipartUpload", "s3:GetBucketLocation", "s3:GetObject", "s3:ListBucket", "s3:ListBucketMultipartUploads", "s3:PutObject"]
    resources = [aws_s3_bucket.lake.arn, "${aws_s3_bucket.lake.arn}/*"]
  }

  statement {
    sid       = "InvokeTheTransform"
    actions   = ["lambda:InvokeFunction", "lambda:GetFunctionConfiguration"]
    resources = ["${aws_lambda_function.transform.arn}:*", aws_lambda_function.transform.arn]
  }

  statement {
    sid       = "WriteItsOwnLogs"
    actions   = ["logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.firehose.arn}:*"]
  }
}

resource "aws_iam_role_policy" "firehose" {
  name   = "read-stream-write-bucket"
  role   = aws_iam_role.firehose.id
  policy = data.aws_iam_policy_document.firehose.json
}

resource "aws_kinesis_firehose_delivery_stream" "events" {
  name        = "week34-events"
  destination = "extended_s3"

  kinesis_source_configuration {
    kinesis_stream_arn = aws_kinesis_stream.events.arn
    role_arn           = aws_iam_role.firehose.arn
  }

  extended_s3_configuration {
    role_arn   = aws_iam_role.firehose.arn
    bucket_arn = aws_s3_bucket.lake.arn

    prefix              = "delivered/"
    error_output_prefix = "processing-failed/"

    # Short on purpose. The default is 300s, and a lab that waits five minutes
    # to see each result does not get re-run enough to be trusted.
    buffering_size     = 1
    buffering_interval = var.buffering_interval

    compression_format = "UNCOMPRESSED"

    processing_configuration {
      enabled = true

      processors {
        type = "Lambda"

        parameters {
          parameter_name  = "LambdaArn"
          parameter_value = "${aws_lambda_function.transform.arn}:$LATEST"
        }
      }
    }

    cloudwatch_logging_options {
      enabled         = true
      log_group_name  = aws_cloudwatch_log_group.firehose.name
      log_stream_name = aws_cloudwatch_log_stream.firehose_s3.name
    }
  }
}

# ---------------------------------------------------------------------------
# The alarm for the thing AWS does not measure
# ---------------------------------------------------------------------------

# There is no Firehose metric for records written to processing-failed/.
# DeliveryToS3.Success counts S3 puts and that prefix is written with a
# successful put; ExecuteProcessing.Success counts invocations, not records.
# The object itself is the signal, so S3 reports it and a rule counts it.
#
# Subtracting SucceedProcessing.Records from DataReadFromKinesisStream.Records
# is not a substitute: a healthy batch read in one minute and processed in the
# next trips it. See results/alarm-healthy-boundary-test.json.
resource "aws_s3_bucket_notification" "lake" {
  bucket      = aws_s3_bucket.lake.id
  eventbridge = true
}

resource "aws_cloudwatch_event_rule" "records_diverted" {
  name        = "week34-records-diverted"
  description = "Objects Firehose writes under the error prefix."

  event_pattern = jsonencode({
    source      = ["aws.s3"]
    detail-type = ["Object Created"]
    detail = {
      bucket = { name = [aws_s3_bucket.lake.id] }
      object = { key = [{ prefix = "processing-failed/" }] }
    }
  })
}

# Counts objects, not records. treat_missing_data is notBreaching because no
# matching object means no datapoint.
resource "aws_cloudwatch_metric_alarm" "records_diverted" {
  alarm_name          = "week34-records-diverted"
  alarm_description   = "Firehose wrote records to processing-failed/. No Firehose metric counts these."
  namespace           = "AWS/Events"
  metric_name         = "MatchedEvents"
  statistic           = "Sum"
  period              = 60
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  evaluation_periods  = 1
  treat_missing_data  = "notBreaching"

  dimensions = {
    RuleName = aws_cloudwatch_event_rule.records_diverted.name
  }
}

# ---------------------------------------------------------------------------
# Reading what landed
# ---------------------------------------------------------------------------

resource "aws_s3_bucket" "athena_results" {
  bucket        = "week34-athena-results-${data.aws_caller_identity.current.account_id}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "athena_results" {
  bucket                  = aws_s3_bucket.athena_results.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_glue_catalog_database" "events" {
  name = "week34_events"
}

# Points at delivered/ only. That is the question the table exists to answer:
# an analyst querying the pipeline's output never sees processing-failed/.
resource "aws_glue_catalog_table" "events" {
  name          = "events"
  database_name = aws_glue_catalog_database.events.name
  table_type    = "EXTERNAL_TABLE"

  parameters = {
    classification = "json"
    EXTERNAL       = "TRUE"
  }

  storage_descriptor {
    location      = "s3://${aws_s3_bucket.lake.id}/delivered/"
    input_format  = "org.apache.hadoop.mapred.TextInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      serialization_library = "org.openx.data.jsonserde.JsonSerDe"
    }

    columns {
      name = "event_id"
      type = "string"
    }
    columns {
      name = "event_type"
      type = "string"
    }
    columns {
      name = "emitted_at"
      type = "string"
    }
    columns {
      name = "payload"
      type = "string"
    }
  }
}

resource "aws_athena_workgroup" "lab" {
  name          = "week34"
  force_destroy = true

  configuration {
    enforce_workgroup_configuration = true

    result_configuration {
      output_location = "s3://${aws_s3_bucket.athena_results.id}/results/"
    }
  }
}
