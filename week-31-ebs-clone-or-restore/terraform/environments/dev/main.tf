# Week 31 -- clone or restore.
#
# Terraform builds only what is measured against: one gp3 volume with a known
# payload, and an instance to read it. The clone, the snapshot and the
# restored volume are created by hand in the console and photographed,
# because the thing worth seeing is which fields each form offers.
#
# The instance is deliberately larger than the week needs. A t3.micro's EBS
# bandwidth is lower than a gp3 volume's baseline, so both the clone and the
# restore would read at the instance's limit and the measurement would show
# no difference -- not because there is none, but because the instrument
# cannot see it. t3.large bursts well above gp3 baseline, and figure 09
# measures the source volume first to prove the instance is not the ceiling.
#
# Deployed in the sandbox member account. The cost guardrail SCP caps volumes
# at 100 GiB and the instance allow-list stops at t3.large; 30 GiB and
# t3.large sit inside both. See governance/README.md.

terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.47, < 7.0"
    }
  }

  # HCP Terraform is the backend for every other week. It was suspended by
  # HashiCorp on 2026-12-09 after they found unauthorized access (HCSEC-2026-64)
  # and was still down when this lab ran, so this week keeps state locally.
  #
  #   cloud {
  #     organization = "Katta"
  #     workspaces { name = "week-31-dev" }
  #   }
  #
  # Consequences, both recorded in the lab guide rather than hidden: there are
  # no HCP run or variable figures for this week, and the credentials come from
  # an assumed role in the shell rather than from OIDC inside a remote run.
  # Restore the cloud block once HCP is back.
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project = "aws-platform-engineering-lab"
      Week    = "31"
      Lab     = "ebs-clone-or-restore"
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

data "aws_caller_identity" "me" {}

# ---------------------------------------------------------------- the reader
# Session Manager rather than a key pair: no SSH port, no key left behind, and
# the commands that measure throughput are auditable in CloudTrail.

resource "aws_iam_role" "reader" {
  name = "week31-reader"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "reader_ssm" {
  role       = aws_iam_role.reader.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "reader" {
  name = "week31-reader"
  role = aws_iam_role.reader.name
}

resource "aws_security_group" "reader" {
  name        = "week31-reader"
  description = "The instance that writes the payload and times reading it back"
  vpc_id      = data.aws_vpc.default.id
}

# Egress only. Session Manager is an outbound connection, so nothing needs to
# reach this instance from outside.
resource "aws_vpc_security_group_egress_rule" "reader_out" {
  security_group_id = aws_security_group.reader.id
  description       = "Session Manager"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_instance" "reader" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = var.instance_type
  subnet_id              = data.aws_subnet.chosen.id
  vpc_security_group_ids = [aws_security_group.reader.id]
  iam_instance_profile   = aws_iam_instance_profile.reader.name
  # Week 30 found the public IPv4 address cost more than every volume and
  # snapshot in that lab, so this started as false. That is wrong here: the
  # default VPC routes to an internet gateway, which does nothing for an
  # instance with no public IP, so the SSM Agent could not reach Systems
  # Manager and the instance was unreachable. The alternative is three
  # interface endpoints (ssm, ssmmessages, ec2messages) at roughly $0.03/hour
  # against $0.005/hour for the address. Cheap is not the same as free.
  associate_public_ip_address = true

  metadata_options {
    http_tokens = "required" # IMDSv2
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 8
  }

  tags = { Name = "week31-reader" }
}

# ------------------------------------------------------------- the data itself
# Encrypted, because a clone of an encrypted volume is always encrypted and an
# unencrypted source would quietly skip the KMS half of the question.
#
# 30 GiB with a 20 GiB payload: large enough that a first read takes long
# enough to time, small enough to stay inside the guardrail and the budget.

resource "aws_ebs_volume" "source" {
  availability_zone = data.aws_subnet.chosen.availability_zone
  size              = var.volume_size
  type              = "gp3"
  encrypted         = true

  tags = { Name = "week31-source" }
}

resource "aws_volume_attachment" "source" {
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.source.id
  instance_id = aws_instance.reader.id
}
