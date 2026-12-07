# Phase 2a - Transaction Search.
#
# Spans sent to X-Ray land in the aws/spans log group, which is what makes
# traces queryable in Omni and gives Ops Agent something to correlate against
# metrics. Without this the Omni trace view is empty.
#
# Transaction Search must be OFF before this is applied. If it was enabled in
# the console first, disable it there or the create fails.

variable "enable_transaction_search" {
  description = "Enable X-Ray Transaction Search in the hub account."
  type        = bool
  default     = true
}

variable "span_indexing_percentage" {
  description = <<-EOT
    Percentage of spans indexed, 0-100. Indexing is what costs money; 10 is
    plenty to demonstrate correlation on a PoC. Raise it for production.
  EOT
  type        = number
  default     = 10

  validation {
    condition     = var.span_indexing_percentage >= 0 && var.span_indexing_percentage <= 100
    error_message = "span_indexing_percentage must be between 0 and 100."
  }
}

# Lets X-Ray write spans into the two log groups it owns. The SourceArn and
# SourceAccount conditions are confused-deputy protection, same pattern as the
# agent roles.
resource "aws_cloudwatch_log_resource_policy" "transaction_search" {
  count = var.enable_transaction_search ? 1 : 0

  policy_name = "TransactionSearchAccess"

  policy_document = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "TransactionSearchXRayAccess"
      Effect    = "Allow"
      Principal = { Service = "xray.amazonaws.com" }
      Action    = "logs:PutLogEvents"
      Resource = [
        "arn:aws:logs:${var.region}:${local.account_id}:log-group:aws/spans:*",
        "arn:aws:logs:${var.region}:${local.account_id}:log-group:/aws/application-signals/data:*",
      ]
      Condition = {
        ArnLike      = { "aws:SourceArn" = "arn:aws:xray:${var.region}:${local.account_id}:*" }
        StringEquals = { "aws:SourceAccount" = local.account_id }
      }
    }]
  })
}

resource "awscc_xray_transaction_search_config" "this" {
  count = var.enable_transaction_search ? 1 : 0

  indexing_percentage = var.span_indexing_percentage

  # The resource policy must exist first or X-Ray cannot write spans.
  depends_on = [aws_cloudwatch_log_resource_policy.transaction_search]
}

output "transaction_search_verify" {
  description = "Should return Destination=CloudWatchLogs, Status=ACTIVE."
  value       = "aws xray get-trace-segment-destination --region ${var.region}"
}
