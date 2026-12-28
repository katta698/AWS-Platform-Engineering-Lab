variable "region" {
  description = "Region for the lab."
  type        = string
  default     = "us-east-1"
}

# One shard is 1 MB/s and 1,000 records/s, far past what the producer sends.
# Capped because shards bill $0.015/hour each with no free tier, so a typo here
# is a standing charge rather than a one-off.
variable "shard_count" {
  description = "Provisioned shards. One is enough for this workload."
  type        = number
  default     = 1

  validation {
    condition     = var.shard_count >= 1 && var.shard_count <= 2
    error_message = "This lab needs one shard. More than two is a billing mistake, not a capacity decision."
  }
}

# 24 hours is the Kinesis default and the whole reason the stream is in front of
# Firehose: it is the window in which a dropped record can still be re-read.
variable "retention_hours" {
  description = "Stream retention. Extended retention past 24h bills extra per shard hour."
  type        = number
  default     = 24

  validation {
    condition     = var.retention_hours >= 24 && var.retention_hours <= 24
    error_message = "Past 24 hours Kinesis bills $0.020 per shard hour for extended retention. The lab does not need it."
  }
}

variable "buffering_interval" {
  description = "Seconds Firehose buffers before writing to S3."
  type        = number
  default     = 60

  validation {
    condition     = var.buffering_interval >= 60 && var.buffering_interval <= 300
    error_message = "Firehose accepts 60-900s; this lab stays between 60 and 300 so a measurement lands while you are watching."
  }
}

# Switched between the two measurements so both readings come from the same
# deployed code. "fail" makes the transform mark every record ProcessingFailed,
# which Firehose diverts to processing-failed/ without retrying.
variable "transform_mode" {
  description = "ok = transform normally; fail = mark every record ProcessingFailed."
  type        = string
  default     = "ok"

  validation {
    condition     = contains(["ok", "fail"], var.transform_mode)
    error_message = "transform_mode must be ok or fail."
  }
}
