variable "region" {
  type    = string
  default = "us-east-1"
}

# 8 RPU is the smallest size that supports vacuum boost and up to 128 TB of
# managed storage. 4 is available in us-east-1 and cheaper, but caps tables at
# 100 columns. The console default is 128.
variable "base_capacity" {
  type    = number
  default = 8

  validation {
    condition     = var.base_capacity <= 16
    error_message = "This is a lab. Above 16 RPU ($6/hour) wants a reason."
  }
}

# Autoscaling cannot quietly undo the base capacity.
variable "max_capacity" {
  type    = number
  default = 16

  validation {
    condition     = var.max_capacity <= 32
    error_message = "This is a lab. Above 32 RPU ($12/hour) wants a reason."
  }
}

# RPU-hours per day before the workgroup is deactivated. At 8 RPU, 2 RPU-hours
# is 15 minutes of continuous querying -- more than the lab's questions need,
# and little enough that breaching it on purpose is quick.
variable "daily_rpu_hour_limit" {
  type    = number
  default = 2
}

variable "budget_limit_usd" {
  type    = string
  default = "1"
}

# Set in the HCP workspace, never committed: it is a personal address.
variable "alert_email" {
  type     = string
  default  = null
  nullable = true
}

# AWS's public sample dataset. Public, free to read, and never leaves AWS.
variable "sample_bucket" {
  type    = string
  default = "redshift-downloads"
}

variable "sample_prefix" {
  type    = string
  default = "tickit"
}
