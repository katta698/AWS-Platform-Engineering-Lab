# Stage 3 of the remediation extends the XFS filesystem, which only the guest
# OS can do. The agent reaches it through SSM, and lab 01's elevated role has
# no ssm:SendCommand at all:
#
#   "Stage 3 failed: the role can't run SSM SendCommand on obs02-app."
#
# So growing the volume was permitted while the step that makes the extra space
# usable was not. On its own, ec2:ModifyVolume leaves a larger device and a
# filesystem that still reports full.

resource "aws_iam_role_policy" "elevated_ssm" {
  name = "obs02-extend-filesystem"
  role = "DevOpsAgent-ElevatedAction-Spoke"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # Same tag gate as the volume actions: only instances the agent is
        # already trusted with. obs02-app carries ops-agent-managed=true.
        Sid       = "SendCommandToManagedInstances"
        Effect    = "Allow"
        Action    = ["ssm:SendCommand"]
        Resource  = "arn:aws:ec2:*:*:instance/*"
        Condition = { StringEquals = { "aws:ResourceTag/ops-agent-managed" = "true" } }
      },
      {
        # SendCommand also authorises against the document. Restricted to the
        # one document the plan uses rather than document/*.
        Sid      = "RunShellScriptDocumentOnly"
        Effect   = "Allow"
        Action   = ["ssm:SendCommand"]
        Resource = "arn:aws:ssm:*::document/AWS-RunShellScript"
      },
      {
        # Reading back the result. Command invocations are not taggable, so
        # these take no resource condition.
        Sid    = "ReadCommandResult"
        Effect = "Allow"
        Action = [
          "ssm:GetCommandInvocation",
          "ssm:ListCommandInvocations",
          "ssm:ListCommands",
          "ssm:DescribeInstanceInformation",
        ]
        Resource = "*"
      },
    ]
  })
}
