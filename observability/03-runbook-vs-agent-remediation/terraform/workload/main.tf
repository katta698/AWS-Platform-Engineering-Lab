terraform {
  required_version = ">= 1.9"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

# Deploys into ent-wkld-dev-sandbox so the investigation is genuinely
# cross-account. Empty uses current credentials.
provider "aws" {
  region = var.region

  assume_role {
    role_arn = var.spoke_account_id == "" ? null : "arn:aws:iam::${var.spoke_account_id}:role/${var.spoke_assume_role_name}"
  }

  # NOTE: unlike lab 01, ops-agent-managed is deliberately NOT a default tag.
  # The whole point of T11 is that one volume carries it and one does not, so
  # applying it to everything would make the negative test impossible to run.
  default_tags {
    tags = {
      lab     = "obs-03"
      expires = var.expires
    }
  }
}

variable "region" {
  type    = string
  default = "us-east-1"
}
variable "spoke_account_id" {
  description = "ent-wkld-dev-sandbox. Empty uses current credentials."
  type        = string
  default     = ""
}
variable "spoke_assume_role_name" {
  type    = string
  default = "OrganizationAccountAccessRole"
}
variable "name_prefix" {
  type    = string
  default = "obs03"
}
variable "expires" { type = string }
variable "data_volume_gb" {
  type    = number
  default = 8
}

variable "datadog_api_key_secret_arn" {
  description = <<-EOT
    Secrets Manager ARN holding the Datadog API key. Never the key itself --
    lab 01 put a webhook secret in a Lambda environment variable and it ended
    up in a screenshot. Leave empty to skip the Datadog agent entirely.
  EOT
  type        = string
  default     = ""
}

variable "enable_otel" {
  description = <<-EOT
    Install a standalone OpenTelemetry Collector. Off by default: it is
    redundant here. The CloudWatch agent is itself an AWS build of the
    OpenTelemetry Collector, and Omni queries metrics directly from CloudWatch
    Metrics rather than through an ingestion path -- so a second collector
    publishes a duplicate copy of the same /proc counters as 148 custom
    metrics at $0.30/metric/month and adds no information.
  EOT
  type        = bool
  default     = false
}

data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
}

data "aws_vpc" "default" { default = true }

# The volumes take their AZ from the subnet, not from the instance. Deriving
# it from the instance makes a cycle once user_data needs the volume id in
# order to mount the tagged volume at /data.
data "aws_subnet" "chosen" {
  id = data.aws_subnets.default.ids[0]
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

# ---------------------------------------------------------------- IAM

resource "aws_iam_role" "app" {
  name = "${var.name_prefix}-app"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

# CloudWatch agent publishes the custom disk metric; SSM is how we reach the
# box without opening a single inbound port.
resource "aws_iam_role_policy_attachment" "cw_agent" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

resource "aws_iam_role_policy" "describe_own_volumes" {
  name = "describe-own-volumes"
  role = aws_iam_role.app.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "FindTheTaggedDataVolume"
      Effect   = "Allow"
      Action   = ["ec2:DescribeVolumes"]
      Resource = "*"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "read_dd_secret" {
  count = var.datadog_api_key_secret_arn == "" ? 0 : 1
  name  = "read-datadog-key"
  role  = aws_iam_role.app.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue"]
      Resource = var.datadog_api_key_secret_arn
    }]
  })
}

resource "aws_iam_instance_profile" "app" {
  name = "${var.name_prefix}-app"
  role = aws_iam_role.app.name
}

# ---------------------------------------------------------------- network

# No ingress at all. Access is SSM Session Manager only.
resource "aws_security_group" "app" {
  name        = "${var.name_prefix}-app"
  description = "No ingress. Egress for agent telemetry only."
  vpc_id      = data.aws_vpc.default.id

  egress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "CloudWatch, SSM, Datadog, OTLP"
  }
}

# ---------------------------------------------------------------- instance

resource "aws_instance" "app" {
  ami = data.aws_ami.al2023.id

  # t3.micro exhausted its CPU credits installing three agents and was then
  # throttled to its 10% baseline. The SSM agent could not get enough CPU to
  # heartbeat, went ConnectionLost, and the box became unreachable -- which
  # looked like a Datadog installer failure and was not.
  #
  # t3.small for headroom, and unlimited credits so a burst cannot strand the
  # instance again. Surplus credits bill at a few cents an hour and only when
  # above baseline.
  instance_type = "t3.small"

  credit_specification {
    cpu_credits = "unlimited"
  }
  subnet_id              = data.aws_subnets.default.ids[0]
  vpc_security_group_ids = [aws_security_group.app.id]
  iam_instance_profile   = aws_iam_instance_profile.app.name

  metadata_options {
    http_tokens = "required" # IMDSv2 only
  }

  user_data = templatefile("${path.module}/user_data.sh.tftpl", {
    region        = var.region
    dd_secret_arn = var.datadog_api_key_secret_arn
    enable_otel   = var.enable_otel
  })

  tags = {
    Name = "${var.name_prefix}-app"
    # The instance is tagged managed so a future lab can test instance-level
    # actions. The volumes below are what T07 and T11 actually turn on.
    ops-agent-managed = "true"
  }
}

# ---------------------------------------------------------------- volumes
#
# Two data volumes, identical except for one tag. That difference is the
# entire blast-radius control, and T11 exists to prove it is real rather
# than decorative.

resource "aws_ebs_volume" "managed" {
  availability_zone = data.aws_subnet.chosen.availability_zone
  size              = var.data_volume_gb
  type              = "gp3"
  encrypted         = true

  tags = {
    Name              = "${var.name_prefix}-data-managed"
    ops-agent-managed = "true" # the branch the remediation is allowed to touch
  }

  # The remediation grows this volume, so terraform must not grow it back.
  # Without this the next plan reads 12 GiB against a declared 8 and tries to
  # shrink, which EBS cannot do -- the apply fails and the lab looks broken.
  # Any volume a runbook is allowed to resize has two owners, and the one that
  # declared it has to concede size.
  lifecycle {
    ignore_changes = [size]
  }
}

resource "aws_ebs_volume" "unmanaged" {
  availability_zone = data.aws_subnet.chosen.availability_zone
  size              = var.data_volume_gb
  type              = "gp3"
  encrypted         = true

  tags = {
    Name = "${var.name_prefix}-data-unmanaged"
    # T11: deliberately NO ops-agent-managed tag. ModifyVolume against this
    # must be denied. If it is not, the control does not work and the lab
    # stops here.
  }
}

resource "aws_volume_attachment" "managed" {
  device_name = "/dev/xvdb"
  volume_id   = aws_ebs_volume.managed.id
  instance_id = aws_instance.app.id
}

resource "aws_volume_attachment" "unmanaged" {
  device_name = "/dev/xvdc"
  volume_id   = aws_ebs_volume.unmanaged.id
  instance_id = aws_instance.app.id
}

# ---------------------------------------------------------------- alarm
#
# disk_used_percent is a custom metric published by the CloudWatch agent.
# EC2 does not expose filesystem usage natively, which is why the agent is
# mandatory rather than optional.

resource "aws_cloudwatch_metric_alarm" "disk" {
  alarm_name          = "${var.name_prefix}-data-disk-high"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "disk_used_percent"
  namespace           = "CWAgent"
  period              = 60
  statistic           = "Average"
  threshold           = 85
  treat_missing_data  = "notBreaching"

  # device is deliberately absent. It depends on EBS attach order -- the first
  # version of this alarm pinned nvme1n1 while /data landed on nvme2n1, so it
  # watched the wrong volume and could never have fired. The agent config sets
  # drop_device so this dimension set is deterministic.
  dimensions = {
    InstanceId = aws_instance.app.id
    path       = "/data"
    fstype     = "xfs"
  }

  alarm_description = "Managed data volume above 85%. Remediation: grow the volume."
}

output "instance_id" { value = aws_instance.app.id }
output "managed_volume_id" { value = aws_ebs_volume.managed.id }
output "unmanaged_volume_id" { value = aws_ebs_volume.unmanaged.id }
output "alarm_name" { value = aws_cloudwatch_metric_alarm.disk.alarm_name }
