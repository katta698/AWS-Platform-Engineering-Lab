locals {
  # Log archive is just another spoke as far as the agent is concerned.
  spoke_account_ids = toset(concat(
    var.workload_account_ids,
    var.log_archive_account_id == "" ? [] : [var.log_archive_account_id],
  ))
}

# The hub account itself, as accountType = monitor.
resource "awscc_devopsagent_association" "monitor" {
  agent_space_id = awscc_devopsagent_agent_space.this.agent_space_id
  service_id     = "aws"

  configuration = {
    aws = merge(
      {
        account_id         = var.monitoring_account_id
        account_type       = "monitor"
        assumable_role_arn = aws_iam_role.agentspace.arn
      },
      var.enable_elevated_actions ? {
        agent_elevated_role_arn = aws_iam_role.elevated[0].arn
      } : {}
    )
  }
}

# Each spoke, as accountType = source. The roles are created by the StackSet
# in stacksets/spoke-accounts - deploy that first or these fail validation.
resource "awscc_devopsagent_association" "source" {
  for_each = local.spoke_account_ids

  agent_space_id = awscc_devopsagent_agent_space.this.agent_space_id
  service_id     = "aws"

  configuration = {
    source_aws = merge(
      {
        account_id         = each.value
        account_type       = "source"
        assumable_role_arn = "arn:aws:iam::${each.value}:role/${var.spoke_readonly_role_name}"
      },
      var.enable_elevated_actions ? {
        agent_elevated_role_arn = "arn:aws:iam::${each.value}:role/${var.spoke_elevated_role_name}"
      } : {}
    )
  }

  depends_on = [awscc_devopsagent_association.monitor]
}
