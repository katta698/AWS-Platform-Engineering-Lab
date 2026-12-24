# The hub's ticket Lambda starts the runbook here.
#
# ARNs are built from account IDs on both sides rather than referenced across
# states, because each side would otherwise need the other to exist first.
# The names are the contract; changing one without the other breaks the trust
# silently, which is why both appear in the output below.

resource "aws_iam_role" "starter" {
  name = "${var.name_prefix}-automation-starter"

  # Trusts the hub account and pins the role in a condition, rather than
  # naming the role as the principal. IAM validates that a principal ARN
  # exists, and the hub's Lambda role cannot exist yet -- it needs this
  # account's volume and instance ids, which are outputs of this apply:
  #
  #   MalformedPolicyDocument: Invalid principal in policy:
  #   "AWS":"arn:aws:iam::<hub>:role/obs03-ticket"
  #
  # aws:PrincipalArn is evaluated at call time, so it grants no more than the
  # direct form and breaks the ordering cycle.
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = "arn:aws:iam::${var.hub_account_id}:root" }
      Action    = "sts:AssumeRole"
      Condition = {
        ArnEquals = {
          "aws:PrincipalArn" = "arn:aws:iam::${var.hub_account_id}:role/${var.name_prefix}-ticket"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "starter" {
  name = "start-the-approval-runbook"
  role = aws_iam_role.starter.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # Only the wrapper document. The hub cannot reach AWS-ExtendEbsVolume
        # directly and so cannot skip the approval step.
        #
        # Both ARN forms. StartAutomationExecution authorises against
        # document/<name>, not the automation-definition/<name>:$version form
        # the console and the docs show:
        #
        #   not authorized to perform: ssm:StartAutomationExecution on
        #   resource: arn:aws:ssm:us-east-1:<acct>:document/obs03-extend-with-approval
        #
        # automation-definition is kept because GetAutomationExecution and
        # version-pinned invocations do use it.
        Sid    = "StartTheWrapperOnly"
        Effect = "Allow"
        Action = ["ssm:StartAutomationExecution"]
        Resource = [
          "arn:aws:ssm:${var.region}:${local.account_id}:document/${aws_ssm_document.extend_with_approval.name}",
          "arn:aws:ssm:${var.region}:${local.account_id}:automation-definition/${aws_ssm_document.extend_with_approval.name}:*",
          "arn:aws:ssm:${var.region}:${local.account_id}:automation-execution/*",
        ]
      },
      {
        # The Jira issue key rides on the execution as a tag, so the
        # completion handler can find its ticket without keeping state.
        # Tagging on create is a separate authorisation from creating.
        Sid      = "TagTheExecutionWithItsTicket"
        Effect   = "Allow"
        Action   = ["ssm:AddTagsToResource"]
        Resource = "arn:aws:ssm:${var.region}:${local.account_id}:automation-execution/*"
      },
      {
        Sid      = "ReadExecutionsToFindTheTicketTag"
        Effect   = "Allow"
        Action = [
          "ssm:DescribeAutomationExecutions",
          "ssm:GetAutomationExecution",
          "ssm:ListTagsForResource",
        ]
        Resource = "*"
      },
      {
        # The caller sizes the resize from the current volume, and refuses to
        # close a ticket while the alarm it opened is still firing.
        Sid      = "SizeTheResizeAndCheckTheOutcome"
        Effect   = "Allow"
        Action   = ["ec2:DescribeVolumes", "cloudwatch:DescribeAlarms"]
        Resource = "*"
      },
      {
        Sid      = "PassTheAutomationRole"
        Effect   = "Allow"
        Action   = ["iam:PassRole"]
        Resource = aws_iam_role.automation.arn
      },
    ]
  })
}

output "starter_role_arn" { value = aws_iam_role.starter.arn }
output "starter_trusts" { value = "arn:aws:iam::${var.hub_account_id}:role/${var.name_prefix}-ticket" }
