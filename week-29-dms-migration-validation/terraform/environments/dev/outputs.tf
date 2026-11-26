output "source_identifier" {
  description = "MySQL, the migration source."
  value       = aws_db_instance.source.identifier
}

output "target_identifier" {
  description = "PostgreSQL, the migration target."
  value       = aws_db_instance.target.identifier
}

output "replication_task_arn" {
  description = "Started by scripts/run_migration.py, not by Terraform."
  value       = aws_dms_replication_task.this.replication_task_arn
}

output "replication_instance_arn" {
  value = aws_dms_replication_instance.this.replication_instance_arn
}

output "writer_function" {
  value = aws_lambda_function.writer.function_name
}

output "target_endpoint_address" {
  description = "Queried for the validation-failures table after the run."
  value       = aws_db_instance.target.address
}
