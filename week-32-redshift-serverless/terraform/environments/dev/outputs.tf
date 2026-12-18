output "workgroup_name" {
  value = aws_redshiftserverless_workgroup.analytics.workgroup_name
}

output "namespace_name" {
  value = aws_redshiftserverless_namespace.analytics.namespace_name
}

output "base_capacity_rpu" {
  description = "What this asked for. The console would have offered 128."
  value       = aws_redshiftserverless_workgroup.analytics.base_capacity
}

output "daily_rpu_hour_limit" {
  description = "RPU-hours per day before the workgroup is deactivated."
  value       = aws_redshiftserverless_usage_limit.daily_rpu_hours.amount
}

output "load_role_arn" {
  description = "Use this in COPY ... IAM_ROLE."
  value       = aws_iam_role.load.arn
}
