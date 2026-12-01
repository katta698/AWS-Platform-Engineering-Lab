variable "region" {
  description = "Region the lab runs in"
  type        = string
  default     = "us-east-1"
}

variable "instance_type" {
  description = "Writer size. The guardrail SCP allows t-family up to large."
  type        = string
  default     = "t3.micro"
}

variable "volume_size" {
  description = "GiB. The guardrail SCP denies anything above 100."
  type        = number
  default     = 8
}
