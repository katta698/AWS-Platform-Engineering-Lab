# IAM is eventually consistent and the service validates the operator role's
# trust policy during creation. Without this the first apply often fails.
resource "time_sleep" "iam_propagation" {
  depends_on      = [aws_iam_role.agentspace, aws_iam_role.operator_app]
  create_duration = "30s"
}

resource "awscc_devopsagent_agent_space" "this" {
  name        = var.agent_space_name
  description = "Lab 02 directed remediation. Scoped to one sandbox account."

  # preferences replaces the whole set on update - omitting a key reverts it
  # to the service default, so always state elevated_actions_enabled.
  preferences = {
    elevated_actions_enabled = var.enable_elevated_actions
  }

  # Identity Center when an instance ARN is supplied, IAM otherwise.
  operator_app = var.idc_instance_arn == "" ? {
    iam = { operator_app_role_arn = aws_iam_role.operator_app.arn }
    } : {
    idc = {
      idc_instance_arn      = var.idc_instance_arn
      operator_app_role_arn = aws_iam_role.operator_app.arn
    }
  }

  tags = [for k, v in var.tags : { key = k, value = v }]

  depends_on = [
    time_sleep.iam_propagation,
    aws_iam_role_policy_attachment.agentspace_access,
    aws_iam_role_policy_attachment.operator_access,
  ]
}
