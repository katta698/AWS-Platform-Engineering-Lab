locals {
  skill_files = {
    finops-rightsizing = "FinOps right-sizing across EC2, EBS, Lambda, DynamoDB and RDS"
    tagging-compliance = "Find untagged resources and identify owners from CloudTrail"
  }
}

# Skills are markdown the agent loads when relevant. Kept in skills/ so they
# are reviewable in a pull request like any other runbook.
resource "awscc_devopsagent_asset" "skill" {
  for_each = local.skill_files

  agent_space_id = awscc_devopsagent_agent_space.this.agent_space_id
  asset_type     = "skill"

  # skill_type and status are set server-side on create. Declaring them
  # keeps plans clean; omitting them makes every plan try to strip them.
  metadata = jsonencode({
    name        = each.key
    description = each.value
    agent_types = ["GENERIC"]
    skill_type  = "USER"
    status      = "ACTIVE"
  })

  files = [{
    path         = "SKILL.md"
    content_text = file("${path.module}/../../skills/${each.key}.md")
  }]
}

# A custom agent scopes the model to one workflow and its skills.
resource "awscc_devopsagent_asset" "finops_agent" {
  agent_space_id = awscc_devopsagent_agent_space.this.agent_space_id
  asset_type     = "custom_agent"

  metadata = jsonencode({
    name   = "finops-auditor"
    status = "ACTIVE"
    tools  = []
    skills = [
      awscc_devopsagent_asset.skill["finops-rightsizing"].asset_id,
      awscc_devopsagent_asset.skill["tagging-compliance"].asset_id,
    ]
  })

  files = [{
    path         = "AGENT.md"
    content_text = file("${path.module}/../../skills/finops-auditor-AGENT.md")
  }]
}

# Weekly rather than daily: right-sizing needs a week of CPU history to be
# worth reading, and every run costs tokens.
resource "awscc_devopsagent_trigger" "finops_weekly" {
  agent_space_id = awscc_devopsagent_agent_space.this.agent_space_id
  type           = "TIME_BASED"

  condition = {
    schedule = { expression = "rate(7 days)" }
  }

  action = jsonencode({
    actionType = "create:task"
    task       = { agent = "custom:${awscc_devopsagent_asset.finops_agent.asset_id}" }
  })

  status = "Active"
}
