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
        Sid      = "StartTheWrapperOnly"
        Effect   = "Allow"
        Action   = ["ssm:StartAutomationExecution"]
        Resource = "arn:aws:ssm:${var.region}:${var.spoke_account_id == "" ? data.aws_caller_identity.current.account_id : var.spoke_account_id}:automation-definition/${aws_ssm_document.extend_with_approval.name}:*"
      },
      {
        Sid      = "ReadExecutionsToFindTheTicketTag"
        Effect   = "Allow"
        Action   = ["ssm:DescribeAutomationExecutions", "ssm:GetAutomationExecution"]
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
