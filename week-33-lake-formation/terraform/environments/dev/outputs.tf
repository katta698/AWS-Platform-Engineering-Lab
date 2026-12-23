output "database" {
  value = aws_glue_catalog_database.people.name
}

output "table" {
  value = aws_glue_catalog_table.employees.name
}

output "analyst_role_arn" {
  description = "Assume this to query as the restricted principal."
  value       = aws_iam_role.analyst.arn
}

output "data_filter" {
  description = "Excludes salary, limits rows to region='emea'."
  value       = aws_lakeformation_data_cells_filter.emea_no_salary.table_data[0].name
}

output "athena_workgroup" {
  value = aws_athena_workgroup.lab.name
}
