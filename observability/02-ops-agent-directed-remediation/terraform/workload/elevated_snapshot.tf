# Let the agent take the snapshot it needs before an irreversible resize.
#
# Lab 01's ScopedDirectedActions grants ec2:ModifyVolume under
# aws:ResourceTag/ops-agent-managed = true, but not ec2:CreateSnapshot. The
# agent could therefore grow a volume permanently and could not take the
# snapshot that would let anyone walk it back. Stage 1 of the first real
# remediation failed on exactly that:
#
#   "Stage 1 failed on a missing ec2:CreateSnapshot permission."
#
# and the agent's own fallback was to skip the snapshot, "so there is no way
# back from the resize". A policy that permits the destructive step and
# forbids the recovery step is a defect, so this adds the missing grant rather
# than working around it.
#
# Added as a separate inline policy so lab 01's StackSet-managed policy is
# left untouched.

resource "aws_iam_role_policy" "elevated_snapshot" {
  name = "obs02-snapshot-before-resize"
  role = "DevOpsAgent-ElevatedAction-Spoke"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # Same tag gate as ec2:ModifyVolume, so the snapshot can only be taken
        # of a volume the agent was already allowed to resize.
        # ec2:CreateSnapshot authorises against TWO resources: the source
        # volume and the snapshot being created. The first version put the tag
        # condition on Resource "*", which passed for the volume and failed on
        # the snapshot, because a snapshot that does not exist yet has no tags:
        #
        #   not authorized to perform: ec2:CreateSnapshot on resource:
        #   arn:aws:ec2:us-east-1::snapshot/*
        #
        # So the tag gate goes on the volume only.
        Sid       = "SnapshotTaggedVolumeOnly"
        Effect    = "Allow"
        Action    = ["ec2:CreateSnapshot"]
        Resource  = "arn:aws:ec2:*:*:volume/*"
        Condition = { StringEquals = { "aws:ResourceTag/ops-agent-managed" = "true" } }
      },
      {
        # The snapshot half, ungated. This widens nothing: a snapshot cannot be
        # created without also being allowed on the source volume, which stays
        # restricted to ops-agent-managed = true above.
        Sid      = "SnapshotResourceHalf"
        Effect   = "Allow"
        Action   = ["ec2:CreateSnapshot"]
        Resource = "arn:aws:ec2:*::snapshot/*"
      },
      {
        # A new snapshot has no tags yet, so the gate above cannot apply to it.
        # Restricted to the snapshot-creation context rather than granted flat.
        Sid      = "TagTheNewSnapshot"
        Effect   = "Allow"
        Action   = ["ec2:CreateTags"]
        Resource = "arn:aws:ec2:*::snapshot/*"
        Condition = {
          StringEquals = { "ec2:CreateAction" = "CreateSnapshot" }
        }
      },
      {
        # Stage 3 waits for the resize to report optimizing or completed, and
        # stage 1 polls the snapshot. Describe calls take no resource gate.
        Sid    = "ReadResizeAndSnapshotProgress"
        Effect = "Allow"
        Action = [
          "ec2:DescribeSnapshots",
          "ec2:DescribeVolumesModifications",
        ]
        Resource = "*"
      },
    ]
  })
}
