variable "region" {
  description = "Region the lab runs in"
  type        = string
  default     = "us-east-1"
}

variable "instance_type" {
  description = <<-EOT
    Reader size. Large enough that the instance is not the bottleneck: a
    t3.micro's EBS bandwidth sits below gp3 baseline, so the clone and the
    restore would read at the same speed for the wrong reason. The guardrail
    SCP allows t-family up to large.
  EOT
  type        = string
  default     = "t3.large"
}

variable "volume_size" {
  description = "GiB. The guardrail SCP denies anything above 100."
  type        = number
  default     = 30
}

variable "payload_gib" {
  description = "Size of the file written to the volume and timed on read back."
  type        = number
  default     = 20
}
