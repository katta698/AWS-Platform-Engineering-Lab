variable "region" {
  description = "Region for the agent space. The aws:SourceArn condition on every spoke role is pinned to this."
  type        = string
  default     = "us-east-1"

  # Ops Agent is only available in these six Regions. A typo here produces a
  # trust policy that validates and then fails at credential time.
  validation {
    condition = contains([
      "us-east-1", "us-west-2", "ap-southeast-2",
      "ap-northeast-1", "eu-central-1", "eu-west-1",
    ], var.region)
    error_message = "Ops Agent is only available in us-east-1, us-west-2, ap-southeast-2, ap-northeast-1, eu-central-1, eu-west-1."
  }
}

variable "monitoring_account_id" {
  description = "Hub account that owns the agent space."
  type        = string
}

variable "workload_account_ids" {
  description = "Spoke accounts running EC2/EBS/Lambda/S3/SQS/DynamoDB/RDS."
  type        = list(string)
  default     = []
}

variable "log_archive_account_id" {
  description = "Centralised CloudTrail / Config / VPC Flow Logs account. Empty to skip."
  type        = string
  default     = ""
}

variable "agent_space_name" {
  description = "Agent space name."
  type        = string
  default     = "Prod-Ops-Space"
}

variable "spoke_readonly_role_name" {
  description = "Read-only role deployed by the StackSet into every spoke. Must match the StackSet parameter."
  type        = string
  default     = "DevOpsAgent-Spoke-ReadOnly"
}

variable "spoke_elevated_role_name" {
  description = "Elevated role deployed by the StackSet into every spoke. Must match the StackSet parameter."
  type        = string
  default     = "DevOpsAgent-ElevatedAction-Spoke"
}

variable "enable_elevated_actions" {
  description = "Master switch for directed actions. Elevated role registrations have no effect while this is false."
  type        = bool
  default     = false
}

variable "idc_instance_arn" {
  description = "IAM Identity Center instance ARN for operator app SSO. Empty falls back to IAM auth."
  type        = string
  default     = ""
}

variable "ops_agent_managed_tag_key" {
  description = "Resources must carry this tag before the elevated role may touch them."
  type        = string
  default     = "ops-agent-managed"
}

variable "tags" {
  description = "Tags applied to the agent space."
  type        = map(string)
  default     = {}
}
