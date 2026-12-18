# Week 32 -- self-service analytics without copies.
#
# Terraform builds the warehouse and the ceiling around it. The loading, the
# querying and the breach test are done by hand in the console and
# photographed: a spend cap you have only ever seen in HCL is a cap you have
# not watched stop anything.
#
# Deployed in the sandbox member account. Redshift Serverless bills
# $0.375/RPU-hour and the console default is 128 RPU ($48/hour). This asks for
# 8. No SCP can cap Redshift capacity -- the service defines no RPU condition
# key -- so the usage limit below is the only real ceiling. See
# governance/README.md.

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
      name = "week-32-dev"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Week    = "32"
      Lab     = "redshift-serverless-self-service"
      Managed = "terraform"
    }
  }
}

data "aws_vpc" "default" {
  default = true
}

# Redshift Serverless requires three subnets in three Availability Zones.
data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

# ---------------------------------------------------------------------------
# Reading the sample data. Scoped to one prefix of one bucket, not s3:*.
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "redshift_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["redshift.amazonaws.com", "redshift-serverless.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "load" {
  name               = "week32-redshift-load"
  assume_role_policy = data.aws_iam_policy_document.redshift_assume.json
}

data "aws_iam_policy_document" "read_sample_data" {
  statement {
    sid       = "ReadTheSalesDataAndNothingElse"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${var.sample_bucket}/${var.sample_prefix}/*"]
  }

  statement {
    sid       = "ListOnlyThatPrefix"
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::${var.sample_bucket}"]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["${var.sample_prefix}/*"]
    }
  }
}

resource "aws_iam_role_policy" "load" {
  name   = "read-sample-sales-data"
  role   = aws_iam_role.load.id
  policy = data.aws_iam_policy_document.read_sample_data.json
}

# ---------------------------------------------------------------------------
# The warehouse
# ---------------------------------------------------------------------------

# No ingress rule at all. Query Editor v2 reaches the workgroup through the
# AWS API, not through this security group, so nothing needs to be opened.
resource "aws_security_group" "workgroup" {
  name        = "week32-redshift-serverless"
  description = "Redshift Serverless workgroup; no inbound access"
  vpc_id      = data.aws_vpc.default.id

  egress {
    description = "Outbound to AWS services"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_redshiftserverless_namespace" "analytics" {
  namespace_name = "week32-analytics"
  db_name        = "sales"
  admin_username = "labadmin"

  # The admin password is generated and held in Secrets Manager rather than
  # written into Terraform state or a variable.
  manage_admin_password = true

  iam_roles            = [aws_iam_role.load.arn]
  default_iam_role_arn = aws_iam_role.load.arn

  # So "who ran what" is answerable after the fact.
  log_exports = ["userlog", "connectionlog", "useractivitylog"]
}

resource "aws_redshiftserverless_workgroup" "analytics" {
  namespace_name = aws_redshiftserverless_namespace.analytics.namespace_name
  workgroup_name = "week32-analytics"

  # The console offers 128 by default. This lab asks for the smallest useful
  # size; max_capacity stops autoscaling from quietly undoing that.
  base_capacity = var.base_capacity
  max_capacity  = var.max_capacity

  publicly_accessible = false
  subnet_ids          = slice(sort(data.aws_subnets.default.ids), 0, 3)
  security_group_ids  = [aws_security_group.workgroup.id]

  config_parameter {
    parameter_key   = "require_ssl"
    parameter_value = "true"
  }

  config_parameter {
    parameter_key   = "enable_user_activity_logging"
    parameter_value = "true"
  }
}

# The ceiling. AWS: the limit is honored and enforced regardless of the
# price-performance target. `deactivate` stops the warehouse rather than
# merely logging, which is the whole point of setting one.
resource "aws_redshiftserverless_usage_limit" "daily_rpu_hours" {
  resource_arn  = aws_redshiftserverless_workgroup.analytics.arn
  usage_type    = "serverless-compute"
  amount        = var.daily_rpu_hour_limit
  period        = "daily"
  breach_action = "deactivate"
}

# A second control that does not depend on Redshift behaving. If the usage
# limit fails, this still notices.
resource "aws_budgets_budget" "lab" {
  name         = "week32-redshift"
  budget_type  = "COST"
  limit_amount = var.budget_limit_usd
  limit_unit   = "USD"
  time_unit    = "DAILY"

  dynamic "notification" {
    for_each = var.alert_email == null ? [] : [var.alert_email]
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = 50
      threshold_type             = "PERCENTAGE"
      notification_type          = "ACTUAL"
      subscriber_email_addresses = [notification.value]
    }
  }
}
