output "agent_space_id" {
  value = awscc_devopsagent_agent_space.this.agent_space_id
}

output "agent_space_arn" {
  description = "Paste into the StackSet AgentSpaceArn parameter."
  value       = awscc_devopsagent_agent_space.this.arn
}

output "agentspace_role_arn" {
  value = aws_iam_role.agentspace.arn
}

output "operator_app_role_arn" {
  value = aws_iam_role.operator_app.arn
}

output "elevated_role_arn" {
  value = try(aws_iam_role.elevated[0].arn, null)
}

output "pass_role_policy_arn" {
  description = "Attach to the principal that registers associations."
  value       = aws_iam_policy.pass_role.arn
}

output "source_association_ids" {
  value = { for k, v in awscc_devopsagent_association.source : k => v.association_id }
}
