# Branch A: the deterministic path.
#
# AWS-ExtendEbsVolume is one aws:executeScript step and has NO approval step,
# so the gate has to be added. obs03-extend-with-approval wraps it: aws:approve
# first, then aws:executeAutomation into the AWS-owned document, which keeps
# the work AWS's and the gate ours.
#
# The wrapped script calls exactly seven APIs -- create_snapshot,
# delete_snapshot, describe_volumes, modify_volume, describe_instance_
# information, send_command, get_command_invocation -- read from the document
# body rather than guessed, and the role below grants six of them.

resource "aws_sns_topic" "approval" {
  name = "${var.name_prefix}-automation-approval"
}

variable "approver_arns" {
  description = <<-EOT
    IAM roles or users allowed to approve. Must be the exact principal ARN:
    aws:approve compares approvers literally, so the account root ARN does NOT
    mean "anyone in this account" the way it does in a resource policy. Set to
    :root first and a signed-in administrator was refused --

      assumed-role/AWSReservedSSO_AdministratorAccess_.../katta698 is not in
      the approver list of step ApproveResize.
      Valid approvers: [arn:aws:iam::<acct>:root]

    An SSO role is named by its role ARN, not the assumed-role session ARN.
  EOT
  type        = list(string)
  default     = []
}

locals {
  approvers = length(var.approver_arns) > 0 ? var.approver_arns : [
    "arn:aws:iam::${local.account_id}:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_AdministratorAccess_1bfac3d21a81713a"
  ]
}

data "aws_caller_identity" "current" {}

locals {
  account_id = var.spoke_account_id == "" ? data.aws_caller_identity.current.account_id : var.spoke_account_id
}

resource "aws_ssm_document" "extend_with_approval" {
  name            = "${var.name_prefix}-extend-with-approval"
  document_type   = "Automation"
  document_format = "YAML"

  content = yamlencode({
    schemaVersion = "0.3"
    description   = "Pause for a human, then run AWS-ExtendEbsVolume."
    assumeRole    = "{{ AutomationAssumeRole }}"
    parameters = {
      VolumeId             = { type = "String" }
      SizeGib              = { type = "String" }
      MountPoint           = { type = "String", default = "/data" }
      InstanceId           = { type = "String" }
      AutomationAssumeRole = { type = "String" }
    }
    mainSteps = [
      {
        name   = "ApproveResize"
        action = "aws:approve"
        # 24 hours, not one. At 3600 the first real approval lapsed overnight
        # and the execution went TimedOut with the disk still full -- the gate
        # failing closed means the fault stays unfixed, so the window has to
        # outlast the time a human might reasonably take to answer.
        timeoutSeconds = 86400
        onFailure      = "Abort"
        inputs = {
          NotificationArn      = aws_sns_topic.approval.arn
          Message              = "Grow {{ VolumeId }} to {{ SizeGib }} GiB on {{ InstanceId }}?"
          MinRequiredApprovals = 1
          Approvers            = local.approvers
        }
      },
      {
        name   = "ExtendVolume"
        action = "aws:executeAutomation"
        inputs = {
          DocumentName = "AWS-ExtendEbsVolume"
          RuntimeParameters = {
            VolumeId             = ["{{ VolumeId }}"]
            SizeGib              = ["{{ SizeGib }}"]
            MountPoint           = ["{{ MountPoint }}"]
            InstanceId           = ["{{ InstanceId }}"]
            keepSnapShot         = ["true"]
            AutomationAssumeRole = ["{{ AutomationAssumeRole }}"]
          }
        }
      },
    ]
  })
}

resource "aws_iam_role" "automation" {
  name = "${var.name_prefix}-AutomationAssumeRole"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ssm.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "automation" {
  name = "${var.name_prefix}-extend-volume"
  role = aws_iam_role.automation.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # The same tag gate the agent's elevated role carries, so the two
        # branches have identical blast radius and T18 means something.
        Sid       = "ResizeTaggedVolumeOnly"
        Effect    = "Allow"
        Action    = ["ec2:ModifyVolume"]
        Resource  = "arn:aws:ec2:*:*:volume/*"
        Condition = { StringEquals = { "aws:ResourceTag/ops-agent-managed" = "true" } }
      },
      {
        # CreateSnapshot authorises against two resources, the source volume
        # and the snapshot being created. A snapshot that does not exist yet
        # has no tags, so the gate goes on the volume half only -- lab 02 lost
        # a remediation stage to putting it on Resource "*".
        Sid       = "SnapshotTaggedVolumeOnly"
        Effect    = "Allow"
        Action    = ["ec2:CreateSnapshot"]
        Resource  = "arn:aws:ec2:*:*:volume/*"
        Condition = { StringEquals = { "aws:ResourceTag/ops-agent-managed" = "true" } }
      },
      {
        Sid      = "SnapshotResourceHalf"
        Effect   = "Allow"
        Action   = ["ec2:CreateSnapshot"]
        Resource = "arn:aws:ec2:*::snapshot/*"
      },
      {
        # The runbook passes TagSpecifications, stamping execution_id on the
        # snapshot, so CreateSnapshot also authorises CreateTags. Without this
        # the call fails UnauthorizedOperation naming CreateSnapshot, not
        # CreateTags, and simulating ec2:CreateSnapshot alone reports allowed:
        # the simulator evaluates the action you name, not the ones the call
        # implies. Scoped to the creation context rather than granted flat.
        Sid      = "TagTheNewSnapshot"
        Effect   = "Allow"
        Action   = ["ec2:CreateTags"]
        Resource = "arn:aws:ec2:*::snapshot/*"
        Condition = {
          StringEquals = { "ec2:CreateAction" = "CreateSnapshot" }
        }
      },
      {
        # SendCommand authorises against the instance and the document
        # separately. Only AWS-RunShellScript: the runbook also references
        # AWS-RunPowerShellScript, which this Linux workload cannot reach.
        Sid       = "SendCommandToManagedInstances"
        Effect    = "Allow"
        Action    = ["ssm:SendCommand"]
        Resource  = "arn:aws:ec2:*:*:instance/*"
        Condition = { StringEquals = { "aws:ResourceTag/ops-agent-managed" = "true" } }
      },
      {
        Sid      = "RunShellScriptDocumentOnly"
        Effect   = "Allow"
        Action   = ["ssm:SendCommand"]
        Resource = "arn:aws:ssm:*::document/AWS-RunShellScript"
      },
      {
        Sid    = "ReadState"
        Effect = "Allow"
        Action = [
          "ec2:DescribeVolumes",
          "ec2:DescribeVolumesModifications",
          "ec2:DescribeSnapshots",
          "ssm:DescribeInstanceInformation",
          "ssm:GetCommandInvocation",
          "ssm:ListCommandInvocations",
        ]
        Resource = "*"
      },
      {
        # The wrapper calls the AWS-owned document through executeAutomation.
        Sid    = "RunTheWrappedDocument"
        Effect = "Allow"
        Action = [
          "ssm:StartAutomationExecution",
          "ssm:GetAutomationExecution",
          "ssm:DescribeAutomationExecutions",
        ]
        Resource = "*"
      },
      {
        Sid      = "PassItselfToTheWrappedDocument"
        Effect   = "Allow"
        Action   = ["iam:PassRole"]
        Resource = aws_iam_role.automation.arn
      },
      {
        # aws:approve publishes the approval request under this role, not a
        # service principal, so the gate fails closed without it:
        #
        #   Step fails when it is sending SNS notification. Systems Manager is
        #   not authorized to perform: SNS:Publish
        Sid      = "NotifyTheApprovers"
        Effect   = "Allow"
        Action   = ["sns:Publish"]
        Resource = aws_sns_topic.approval.arn
      },
    ]
  })
}

# ec2:DeleteSnapshot is deliberately NOT granted. The wrapped script calls it
# only when keepSnapShot is false, which the wrapper never sets. A permission
# granted for a code path that is never taken is a permission nobody reviews.

output "automation_role_arn" { value = aws_iam_role.automation.arn }
output "approval_topic_arn" { value = aws_sns_topic.approval.arn }
output "runbook_name" { value = aws_ssm_document.extend_with_approval.name }
