output "volume_id" {
  description = "The volume every protection test is run against"
  value       = aws_ebs_volume.data.id
}

output "instance_id" {
  description = "Writer, reachable through Session Manager"
  value       = aws_instance.writer.id
}

output "availability_zone" {
  description = "Volume and instance share an AZ; a clone could not cross it"
  value       = aws_ebs_volume.data.availability_zone
}

output "dlm_role_arn" {
  description = "Role the console's lifecycle policy should be pointed at"
  value       = aws_iam_role.dlm.arn
}
