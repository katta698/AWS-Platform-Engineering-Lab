variable "region" {
  description = "One region. A migration between engines does not need two."
  type        = string
  default     = "us-east-1"
}

variable "source_engine_version" {
  description = "MySQL, orderable on db.t4g.micro, verified 2026-11-26."
  type        = string
  default     = "8.4.9"
}

variable "target_engine_version" {
  description = "PostgreSQL, orderable on db.t4g.micro, verified 2026-11-26."
  type        = string
  default     = "15.18"
}

variable "replication_instance_class" {
  description = <<-EOT
    dms.t3.small is the smallest class actually orderable in us-east-1.
    dms.t3.micro is in the Price List API at $0.0186/hr and is not in
    describe-orderable-replication-instances, so it cannot be created.
  EOT
  type        = string
  default     = "dms.t3.small"
}
