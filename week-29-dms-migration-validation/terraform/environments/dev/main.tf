# Week 29 -- complete is not the same claim as correct.
#
# MySQL to PostgreSQL through DMS, with data validation on. The task reports
# rows moved; validation reports whether they still mean the same thing. The
# gap between those two answers is the week.
#
# First week deployed into the sandbox member account rather than the
# management account, because the cost guardrail SCP cannot apply to the
# management account at all. See governance/README.md.
#
# Cost: two db.t4g.micro at $0.016/hr, dms.t3.small at $0.0372/hr, storage on
# top. DMS Serverless would be $0.0819/DCU-hr against a 1 DCU floor -- 2.2x --
# for a migration whose size is known in advance.

terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.47, < 7.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = ">= 2.4"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.6"
    }
  }

  cloud {
    organization = "Katta"

    workspaces {
      name = "week-29-dev"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = local.tags
  }
}

locals {
  name = "week29-dms"

  tags = {
    Project = "AWS-Platform-Engineering-Lab"
    Week    = "29"
  }
}

# ── Network ─────────────────────────────────────────────────────────────────
#
# The default VPC. Nothing here needs a custom one, and a NAT gateway would
# cost more per hour than every other resource combined.

data "aws_vpc" "default" {
  default = true
}

# Local Zones sort ahead of regular AZs, and both a DB subnet group and a DMS
# replication subnet group reject a Local Zone subnet.
data "aws_availability_zones" "usable" {
  state = "available"

  filter {
    name   = "zone-type"
    values = ["availability-zone"]
  }
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }

  filter {
    name   = "availability-zone"
    values = data.aws_availability_zones.usable.names
  }
}

resource "aws_db_subnet_group" "databases" {
  name       = local.name
  subnet_ids = data.aws_subnets.default.ids
}

resource "aws_dms_replication_subnet_group" "this" {
  replication_subnet_group_id          = local.name
  replication_subnet_group_description = "Week 29 DMS replication"
  subnet_ids                           = data.aws_subnets.default.ids

  # DMS reads dms-vpc-role while creating this, so the attachment has to be
  # in place first. Terraform cannot infer that from the arguments.
  depends_on = [aws_iam_role_policy_attachment.dms_vpc]
}

# ── Security groups ─────────────────────────────────────────────────────────

resource "aws_security_group" "databases" {
  name        = "${local.name}-db"
  description = "MySQL and PostgreSQL, reachable from DMS and the writer only"
  vpc_id      = data.aws_vpc.default.id
}

resource "aws_security_group" "dms" {
  name        = "${local.name}-dms"
  description = "The replication instance"
  vpc_id      = data.aws_vpc.default.id
}

resource "aws_security_group" "writer" {
  name        = "${local.name}-writer"
  description = "The function writing to the source during the load"
  vpc_id      = data.aws_vpc.default.id
}

resource "aws_vpc_security_group_ingress_rule" "mysql_from_dms" {
  security_group_id            = aws_security_group.databases.id
  referenced_security_group_id = aws_security_group.dms.id
  from_port                    = 3306
  to_port                      = 3306
  ip_protocol                  = "tcp"
  description                  = "MySQL from the replication instance"
}

resource "aws_vpc_security_group_ingress_rule" "postgres_from_dms" {
  security_group_id            = aws_security_group.databases.id
  referenced_security_group_id = aws_security_group.dms.id
  from_port                    = 5432
  to_port                      = 5432
  ip_protocol                  = "tcp"
  description                  = "PostgreSQL from the replication instance"
}

resource "aws_vpc_security_group_ingress_rule" "mysql_from_writer" {
  security_group_id            = aws_security_group.databases.id
  referenced_security_group_id = aws_security_group.writer.id
  from_port                    = 3306
  to_port                      = 3306
  ip_protocol                  = "tcp"
  description                  = "MySQL from the writer function"
}

# DMS needs to reach both databases. Egress is to the database group only --
# the replication instance has no route to the internet.
resource "aws_vpc_security_group_egress_rule" "dms_to_databases" {
  security_group_id            = aws_security_group.dms.id
  referenced_security_group_id = aws_security_group.databases.id
  from_port                    = 0
  to_port                      = 65535
  ip_protocol                  = "tcp"
  description                  = "Both engines, source and target"
}

# The writer also reads the TARGET after the migration, to show what
# validation wrote. Both databases, one function.
resource "aws_vpc_security_group_ingress_rule" "postgres_from_writer" {
  security_group_id            = aws_security_group.databases.id
  referenced_security_group_id = aws_security_group.writer.id
  from_port                    = 5432
  to_port                      = 5432
  ip_protocol                  = "tcp"
  description                  = "PostgreSQL from the writer function"
}

resource "aws_vpc_security_group_egress_rule" "writer_to_postgres" {
  security_group_id            = aws_security_group.writer.id
  referenced_security_group_id = aws_security_group.databases.id
  from_port                    = 5432
  to_port                      = 5432
  ip_protocol                  = "tcp"
  description                  = "Reading the validation-failures table"
}

resource "aws_vpc_security_group_egress_rule" "writer_to_mysql" {
  security_group_id            = aws_security_group.writer.id
  referenced_security_group_id = aws_security_group.databases.id
  from_port                    = 3306
  to_port                      = 3306
  ip_protocol                  = "tcp"
  description                  = "The source only. No NAT, no internet."
}

# ── Source: MySQL ───────────────────────────────────────────────────────────

resource "random_password" "db" {
  length  = 32
  special = false
}

# CDC reads the binary log, and MySQL's default log format does not carry
# enough to reconstruct a row change. Without this the full load succeeds and
# CDC fails, which is the confusing order to discover it in.
resource "aws_db_parameter_group" "mysql_cdc" {
  name_prefix = "${local.name}-mysql-"
  family      = "mysql8.4"

  parameter {
    name         = "binlog_format"
    value        = "ROW"
    apply_method = "pending-reboot"
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_db_instance" "source" {
  identifier     = "${local.name}-source"
  engine         = "mysql"
  engine_version = var.source_engine_version
  instance_class = "db.t4g.micro"

  allocated_storage = 20
  storage_type      = "gp2"
  storage_encrypted = true

  db_name  = "shop"
  username = "labadmin"
  password = random_password.db.result

  parameter_group_name   = aws_db_parameter_group.mysql_cdc.name
  db_subnet_group_name   = aws_db_subnet_group.databases.name
  vpc_security_group_ids = [aws_security_group.databases.id]
  publicly_accessible    = false

  # DMS reads the binary log, which only exists when backups are on.
  backup_retention_period = 1

  apply_immediately   = true
  skip_final_snapshot = true
}

# ── Target: PostgreSQL ──────────────────────────────────────────────────────

resource "aws_db_instance" "target" {
  identifier     = "${local.name}-target"
  engine         = "postgres"
  engine_version = var.target_engine_version
  instance_class = "db.t4g.micro"

  allocated_storage = 20
  storage_type      = "gp2"
  storage_encrypted = true

  db_name  = "shop"
  username = "labadmin"
  password = random_password.db.result

  db_subnet_group_name   = aws_db_subnet_group.databases.name
  vpc_security_group_ids = [aws_security_group.databases.id]
  publicly_accessible    = false

  apply_immediately   = true
  skip_final_snapshot = true
}

# ── The two roles DMS looks up by name ──────────────────────────────────────
#
# "You must use these exact role names as shown: dms-vpc-role,
# dms-cloudwatch-logs-role. AWS DMS looks for these roles by name."
#
# The console creates them silently the first time anyone opens DMS, which is
# why an account that has ever used the console appears to need nothing. A
# fresh account driven only by Terraform fails on CreateReplicationSubnetGroup
# with "The IAM Role ... is not configured properly", which does not mention
# that the role is missing entirely.
#
# aws:SourceAccount is AWS's own confused-deputy guard: DMS may assume these
# only for resources in this account.

data "aws_caller_identity" "current" {}

locals {
  dms_assume = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "dms.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = data.aws_caller_identity.current.account_id
        }
      }
    }]
  })
}

resource "aws_iam_role" "dms_vpc" {
  name               = "dms-vpc-role"
  assume_role_policy = local.dms_assume
}

resource "aws_iam_role_policy_attachment" "dms_vpc" {
  role       = aws_iam_role.dms_vpc.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonDMSVPCManagementRole"
}

resource "aws_iam_role" "dms_logs" {
  name               = "dms-cloudwatch-logs-role"
  assume_role_policy = local.dms_assume
}

resource "aws_iam_role_policy_attachment" "dms_logs" {
  role       = aws_iam_role.dms_logs.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonDMSCloudWatchLogsRole"
}

# ── DMS ─────────────────────────────────────────────────────────────────────

resource "aws_dms_replication_instance" "this" {
  replication_instance_id    = local.name
  replication_instance_class = var.replication_instance_class
  allocated_storage          = 50

  replication_subnet_group_id = aws_dms_replication_subnet_group.this.id
  vpc_security_group_ids      = [aws_security_group.dms.id]
  publicly_accessible         = false
  multi_az                    = false

  apply_immediately = true
}

# MySQL will not take ssl_mode = "require". AWS's own compatibility table
# marks require "Not supported" for MySQL and "Supported" for PostgreSQL, so
# the same setting that works on the target is rejected on the source. The
# secure MySQL modes, verify-ca and verify-full, both need a CA certificate,
# which is the step most walkthroughs skip by leaving SSL at "none".
resource "aws_dms_certificate" "rds_ca" {
  certificate_id  = "${local.name}-rds-ca"
  certificate_pem = file("${path.module}/rds-global-bundle.pem")
}

resource "aws_dms_endpoint" "source" {
  endpoint_id   = "${local.name}-source"
  endpoint_type = "source"
  engine_name   = "mysql"

  server_name     = aws_db_instance.source.address
  port            = 3306
  username        = aws_db_instance.source.username
  password        = random_password.db.result
  database_name   = aws_db_instance.source.db_name
  ssl_mode        = "verify-ca"
  certificate_arn = aws_dms_certificate.rds_ca.certificate_arn
}

resource "aws_dms_endpoint" "target" {
  endpoint_id   = "${local.name}-target"
  endpoint_type = "target"
  engine_name   = "postgres"

  server_name   = aws_db_instance.target.address
  port          = 5432
  username      = aws_db_instance.target.username
  password      = random_password.db.result
  database_name = aws_db_instance.target.db_name
  ssl_mode      = "require"
}

resource "aws_dms_replication_task" "this" {
  replication_task_id      = local.name
  replication_instance_arn = aws_dms_replication_instance.this.replication_instance_arn
  source_endpoint_arn      = aws_dms_endpoint.source.endpoint_arn
  target_endpoint_arn      = aws_dms_endpoint.target.endpoint_arn

  # Full load alone would never show whether changes made during the load
  # arrive. CDC is the half that matters for a cutover decision.
  migration_type = "full-load-and-cdc"

  table_mappings = jsonencode({
    rules = [
      {
        "rule-type"      = "selection"
        "rule-id"        = "1"
        "rule-name"      = "all-tables"
        "object-locator" = { "schema-name" = "shop", "table-name" = "%" }
        "rule-action"    = "include"
      },
      # The remedy. MySQL BIGINT UNSIGNED reaches 18446744073709551615;
      # PostgreSQL bigint stops at 9223372036854775807, and the target rejects
      # the value with "out of range for type bigint". DMS maps the type
      # across without checking whether the range survives, the bulk load
      # aborts, and the table lands with zero rows while the task still shows
      # 100%. Widening the column on the way over is the documented fix.
      {
        "rule-type"   = "transformation"
        "rule-id"     = "2"
        "rule-name"   = "widen-big-unsigned"
        "rule-target" = "column"
        "object-locator" = {
          "schema-name" = "shop"
          "table-name"  = "orders"
          "column-name" = "big_unsigned"
        }
        "rule-action" = "change-data-type"
        "data-type"   = { "type" = "string", "length" = "20" }
      },
    ]
  })

  # EnableValidation is the whole point. Without it the task reports rows
  # moved and nothing compares them, which is the default and the trap.
  replication_task_settings = jsonencode({
    ValidationSettings = {
      EnableValidation = true
      # Mismatches are written to awsdms_control.awsdms_validation_failures_v1
      # on the target. Validation stops after 10,000 failures.
      FailureMaxCount = 10000
    }
    Logging = {
      EnableLogging = true
    }
    # Recreate the target table, so the widened column actually takes effect.
    # A transformation that alters the target schema does nothing on a resumed
    # task against an existing table.
    FullLoadSettings = {
      TargetTablePrepMode = "DROP_AND_CREATE"
    }
  })

  # Started by scripts/run_migration.py so the write load and the load start
  # together. Terraform starting it would race the writer.
  start_replication_task = false
}

# ── Write load during the migration ─────────────────────────────────────────
#
# A Lambda rather than anything longer-lived: it writes on demand, nothing
# runs between invocations, and one writer is enough. An ECS task would be the
# answer only if the load had to be sustained for hours.

data "archive_file" "writer" {
  type        = "zip"
  source_dir  = "${path.module}/build"
  output_path = "${path.module}/writer.zip"
}

resource "aws_iam_role" "writer" {
  name = "${local.name}-writer"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "writer_vpc" {
  role       = aws_iam_role.writer.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_lambda_function" "writer" {
  function_name = "${local.name}-writer"
  role          = aws_iam_role.writer.arn
  handler       = "handler.handler"
  runtime       = "python3.13"
  timeout       = 300
  memory_size   = 512

  filename         = data.archive_file.writer.output_path
  source_code_hash = data.archive_file.writer.output_base64sha256

  vpc_config {
    subnet_ids         = data.aws_subnets.default.ids
    security_group_ids = [aws_security_group.writer.id]
  }

  environment {
    variables = {
      DB_HOST     = aws_db_instance.source.address
      DB_NAME     = aws_db_instance.source.db_name
      DB_USER     = aws_db_instance.source.username
      DB_PASS     = random_password.db.result
      TARGET_HOST = aws_db_instance.target.address
    }
  }
}
