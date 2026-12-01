# Week 30 -- what actually protects a snapshot.
#
# Terraform builds only the thing being protected: one gp3 volume with real
# data on it, and an instance to write that data. Every protection control --
# the snapshot, the lifecycle policy, the Recycle Bin rule, the locks, the
# deletions and the restore -- is applied by hand in the console and
# photographed, because a control you have only ever seen in HCL is a control
# you have not watched refuse anything.
#
# Deployed in the sandbox member account. The cost guardrail SCP caps volumes
# at 100 GiB and denies io1/io2/io2a and in-place resize; 8 GiB of gp3 sits
# well inside it. See governance/README.md.

terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.47, < 7.0"
    }
  }

  cloud {
    organization = "Katta"

    workspaces {
      name = "week-30-dev"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project = "aws-platform-engineering-lab"
      Week    = "30"
      Lab     = "ebs-snapshot-protection"
    }
  }
}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

data "aws_subnet" "chosen" {
  id = data.aws_subnets.default.ids[0]
}

data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-kernel-6.*-x86_64"]
  }
}

# ---------------------------------------------------------------- the writer
# Session Manager rather than a key pair: no SSH port, no key to leave behind,
# and the commands that write the data are auditable in CloudTrail.

resource "aws_iam_role" "writer" {
  name = "week30-writer"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "writer_ssm" {
  role       = aws_iam_role.writer.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "writer" {
  name = "week30-writer"
  role = aws_iam_role.writer.name
}

resource "aws_security_group" "writer" {
  name        = "week30-writer"
  description = "The instance that writes data onto the volume"
  vpc_id      = data.aws_vpc.default.id
}

# Egress only. Session Manager is an outbound connection to the SSM endpoints,
# so nothing needs to reach this instance from outside.
resource "aws_vpc_security_group_egress_rule" "writer_out" {
  security_group_id = aws_security_group.writer.id
  description       = "Session Manager and package install"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_instance" "writer" {
  ami                         = data.aws_ami.al2023.id
  instance_type               = var.instance_type
  subnet_id                   = data.aws_subnet.chosen.id
  vpc_security_group_ids      = [aws_security_group.writer.id]
  iam_instance_profile        = aws_iam_instance_profile.writer.name
  associate_public_ip_address = true

  metadata_options {
    http_tokens = "required" # IMDSv2
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 8
  }

  tags = { Name = "week30-writer" }
}

# ------------------------------------------------------------- the data itself
# The volume under test. Encrypted, because a snapshot inherits the volume's
# encryption and an unencrypted one would quietly skip the KMS half of every
# copy question this lab asks.

resource "aws_ebs_volume" "data" {
  availability_zone = data.aws_subnet.chosen.availability_zone
  size              = var.volume_size
  type              = "gp3"
  encrypted         = true

  tags = {
    Name   = "week30-data"
    Backup = "daily" # the tag the lifecycle policy will select on
  }
}

resource "aws_volume_attachment" "data" {
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.data.id
  instance_id = aws_instance.writer.id
}

# ------------------------------------------------------- lifecycle manager role
# Data Lifecycle Manager needs a role it can assume. The console offers to
# create a default one on first use; declaring it here means the policy built
# in the console has a role waiting, and that the role is destroyed with the
# rest of the week.

resource "aws_iam_role" "dlm" {
  name = "week30-dlm-lifecycle"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "dlm.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.me.account_id }
      }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "dlm" {
  role       = aws_iam_role.dlm.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSDataLifecycleManagerServiceRole"
}

data "aws_caller_identity" "me" {}

# ---------------------------------------------------------- lifecycle policy
# Figure 06 shows the console wizard with every setting marked, which is what
# a reader follows. The policy object itself is infrastructure, like the
# volume and the roles, so it is declared rather than clicked.
#
# The schedule never fires during the lab: it runs daily at 03:00 UTC and the
# stack lives for hours. That is deliberate. What this demonstrates is that
# the policy selects volumes by TAG, and that its retention count is the only
# thing standing between an automatically created snapshot and deletion.

resource "aws_dlm_lifecycle_policy" "daily" {
  description        = "week30 daily snapshots"
  execution_role_arn = aws_iam_role.dlm.arn
  state              = "ENABLED"

  policy_details {
    resource_types = ["VOLUME"]

    target_tags = {
      Backup = "daily"
    }

    schedule {
      name = "daily-0300-utc"

      create_rule {
        interval      = 24
        interval_unit = "HOURS"
        times         = ["03:00"]
      }

      retain_rule {
        count = 3
      }

      copy_tags = true
    }
  }
}
