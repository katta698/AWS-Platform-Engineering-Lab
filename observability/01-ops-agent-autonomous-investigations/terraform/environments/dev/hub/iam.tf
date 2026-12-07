data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id

  # Every trust policy is pinned to this. The Region must match the agent
  # space's Region or the live assume-role fails even though validation says
  # "valid". Widen to arn:aws:aidevops:*:... only for multi-Region spaces.
  agentspace_arn_pattern = "arn:aws:aidevops:${var.region}:${var.monitoring_account_id}:agentspace/*"

  # Ops Agent uses three STS actions. Omitting SetSourceIdentity or TagSession
  # makes directed actions fail at credential time with a valid status.
  sts_actions = ["sts:AssumeRole", "sts:SetSourceIdentity", "sts:TagSession"]
}

# Confused-deputy protection: SourceAccount pins the caller to this org's
# monitoring account, SourceArn pins it to an agent space in that account.
data "aws_iam_policy_document" "agent_trust" {
  statement {
    effect  = "Allow"
    actions = local.sts_actions

    principals {
      type        = "Service"
      identifiers = ["aidevops.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [var.monitoring_account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = [local.agentspace_arn_pattern]
    }
  }
}

# ---------------------------------------------------------------- agent space

resource "aws_iam_role" "agentspace" {
  name                 = "DevOpsAgentRole-AgentSpace-${var.agent_space_name}"
  description          = "Assumed by Ops Agent to investigate the monitoring account"
  assume_role_policy   = data.aws_iam_policy_document.agent_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "agentspace_access" {
  role       = aws_iam_role.agentspace.name
  policy_arn = "arn:aws:iam::aws:policy/AIDevOpsAgentAccessPolicy"
}

# Resource Explorer backs topology discovery; the agent creates its own
# service-linked role on first use and needs this to do it.
resource "aws_iam_role_policy" "agentspace_slr" {
  name = "ResourceExplorerServiceLinkedRole"
  role = aws_iam_role.agentspace.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "iam:CreateServiceLinkedRole"
      Resource = "arn:aws:iam::${local.account_id}:role/aws-service-role/resource-explorer-2.amazonaws.com/*"
      Condition = {
        StringEquals = { "iam:AWSServiceName" = "resource-explorer-2.amazonaws.com" }
      }
    }]
  })
}

# ---------------------------------------------------------------- operator app

# Operator app trust needs only AssumeRole + TagSession, not SetSourceIdentity.
data "aws_iam_policy_document" "operator_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole", "sts:TagSession"]

    principals {
      type        = "Service"
      identifiers = ["aidevops.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [var.monitoring_account_id]
    }
  }
}

resource "aws_iam_role" "operator_app" {
  name               = "DevOpsAgentRole-WebappAdmin-${var.agent_space_name}"
  description        = "Operator app role - the humans who approve directed actions"
  assume_role_policy = data.aws_iam_policy_document.operator_trust.json
}

resource "aws_iam_role_policy_attachment" "operator_access" {
  role       = aws_iam_role.operator_app.name
  policy_arn = "arn:aws:iam::aws:policy/AIDevOpsOperatorAppAccessPolicy"
}

# ------------------------------------------------- elevated role, hub account

# The ceiling of what the agent can ever do here. Not a standing grant: every
# action still needs operator approval and is further scoped by a session
# policy to the one approved operation.
data "aws_iam_policy_document" "elevated_actions" {
  # Non-destructive capacity and throughput changes, tag-gated.
  statement {
    sid    = "TagScopedMutations"
    effect = "Allow"
    actions = [
      "ec2:ModifyVolume",
      "autoscaling:SetDesiredCapacity",
      "lambda:PutFunctionConcurrency",
      "dynamodb:UpdateTable",
      "rds:ModifyDBInstance",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/${var.ops_agent_managed_tag_key}"
      values   = ["true"]
    }
  }

  # PurgeQueue is irreversible, so it is restricted by name as well as by tag.
  statement {
    sid       = "PurgeDeadLetterQueuesOnly"
    effect    = "Allow"
    actions   = ["sqs:PurgeQueue"]
    resources = ["arn:aws:sqs:${var.region}:${local.account_id}:*-dlq"]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/${var.ops_agent_managed_tag_key}"
      values   = ["true"]
    }
  }

  # Tag remediation. Deliberately not gated on the managed tag - the whole
  # point is to tag things that are currently untagged.
  statement {
    sid    = "TagRemediation"
    effect = "Allow"
    actions = [
      "ec2:CreateTags",
      "s3:PutBucketTagging",
      "rds:AddTagsToResource",
      "lambda:TagResource",
      "dynamodb:TagResource",
    ]
    resources = ["*"]
  }

  # Read-only context the agent needs to decide what to change.
  statement {
    sid    = "ReadForDecision"
    effect = "Allow"
    actions = [
      "ec2:DescribeVolumes",
      "ec2:DescribeInstances",
      "autoscaling:DescribeAutoScalingGroups",
      "lambda:GetFunctionConcurrency",
      "sqs:GetQueueAttributes",
      "dynamodb:DescribeTable",
      "rds:DescribeDBInstances",
      "cloudwatch:GetMetricData",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "elevated_actions" {
  name        = "DevOpsAgent-ElevatedAction-Scoped"
  description = "Least-privilege ceiling for Ops Agent directed actions"
  policy      = data.aws_iam_policy_document.elevated_actions.json
}

resource "aws_iam_role" "elevated" {
  count = var.enable_elevated_actions ? 1 : 0

  name               = "DevOpsAgent-ElevatedAction-Hub"
  description        = "Directed actions in the monitoring account"
  assume_role_policy = data.aws_iam_policy_document.agent_trust.json
}

resource "aws_iam_role_policy_attachment" "elevated" {
  count = var.enable_elevated_actions ? 1 : 0

  role       = aws_iam_role.elevated[0].name
  policy_arn = aws_iam_policy.elevated_actions.arn
}

# Registering a role on an association requires iam:PassRole on the role
# WILDCARD. A policy scoped to specific role ARNs does not satisfy the check.
resource "aws_iam_policy" "pass_role" {
  name        = "DevOpsAgent-PassRole"
  description = "Attach to whoever runs terraform apply or the setup script"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "iam:PassRole"
      Resource  = "arn:aws:iam::${local.account_id}:role/*"
      Condition = { StringEquals = { "iam:PassedToService" = "aidevops.amazonaws.com" } }
    }]
  })
}
