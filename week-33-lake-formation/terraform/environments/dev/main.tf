# Week 33 -- a column filter that does nothing.
#
# Terraform builds the lake, the table, the restricted role and the data
# filter. The grants that break the filter are made by hand in the console and
# photographed, because a permission model you have only ever seen in HCL is a
# model you have not watched fail.
#
# AWS documents the failure plainly: "For a principal with the ALTER, DROP,
# DELETE, or INSERT permission on a table, if you grant the SELECT permission
# with column filtering, it has no effect." This week measures that.
#
# Deployed in the sandbox member account. Lake Formation itself is free; the
# cost is Athena at $5/TB with a 10 MB minimum per query, a crawler-free Glue
# catalog inside the 1M-object free tier, and pennies of S3.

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
      name = "week-33-dev"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Week    = "33"
      Lab     = "lake-formation-fine-grained-access"
      Managed = "terraform"
    }
  }
}

data "aws_caller_identity" "current" {}

# The run assumes a role, so the ARN that Lake Formation must trust is the
# role itself, not the assumed-role session.
data "aws_iam_session_context" "current" {
  arn = data.aws_caller_identity.current.arn
}

# ---------------------------------------------------------------------------
# The lake: one bucket of employee records, one for Athena's output.
# ---------------------------------------------------------------------------

resource "aws_s3_bucket" "lake" {
  bucket        = "week33-lake-${data.aws_caller_identity.current.account_id}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "lake" {
  bucket                  = aws_s3_bucket.lake.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "lake" {
  bucket = aws_s3_bucket.lake.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket" "athena_results" {
  bucket        = "week33-athena-results-${data.aws_caller_identity.current.account_id}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "athena_results" {
  bucket                  = aws_s3_bucket.athena_results.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Invented records. Nothing here is a real person; the point is that two of
# these columns are the kind a filter is supposed to hide.
resource "aws_s3_object" "employees" {
  bucket  = aws_s3_bucket.lake.id
  key     = "employees/employees.csv"
  content = <<-CSV
    1,Ada Okafor,emea,ada.okafor@example.invalid,118000
    2,Ben Marsh,emea,ben.marsh@example.invalid,96000
    3,Chen Wei,apac,chen.wei@example.invalid,131000
    4,Dara Singh,apac,dara.singh@example.invalid,87000
    5,Eve Lindqvist,amer,eve.lindqvist@example.invalid,154000
    6,Femi Adeyemi,amer,femi.adeyemi@example.invalid,102000
  CSV
}

# ---------------------------------------------------------------------------
# The catalogue. No crawler: the schema is known, and a crawler would bill a
# DPU-minute to rediscover what we already wrote.
# ---------------------------------------------------------------------------

resource "aws_glue_catalog_database" "people" {
  name = "week33_people"
}

resource "aws_glue_catalog_table" "employees" {
  name          = "employees"
  database_name = aws_glue_catalog_database.people.name
  table_type    = "EXTERNAL_TABLE"

  parameters = {
    classification = "csv"
    EXTERNAL       = "TRUE"
  }

  storage_descriptor {
    location      = "s3://${aws_s3_bucket.lake.id}/employees/"
    input_format  = "org.apache.hadoop.mapred.TextInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      serialization_library = "org.apache.hadoop.hive.serde2.OpenCSVSerde"
      parameters = {
        separatorChar = ","
      }
    }

    columns {
      name = "id"
      type = "string"
    }
    columns {
      name = "full_name"
      type = "string"
    }
    columns {
      name = "region"
      type = "string"
    }
    columns {
      name = "email"
      type = "string"
    }
    columns {
      name = "salary"
      type = "string"
    }
  }
}

# ---------------------------------------------------------------------------
# Lake Formation. Two settings decide whether any of this means anything.
# ---------------------------------------------------------------------------

# Lake Formation does nothing by default: it grants Super to the pseudo-group
# IAMAllowedPrincipals on everything, so IAM alone still decides access. Naming
# an admin and clearing the two default-permission lists is what switches real
# enforcement on. Skip this and every filter below is decoration.
resource "aws_lakeformation_data_lake_settings" "this" {
  # Two admins on purpose. The Terraform run role creates the lake; the console
  # role is how a human looks at it and how the grants in this lab are made and
  # photographed. A lake only one automation can administer cannot be shown.
  admins = distinct([
    data.aws_iam_session_context.current.issuer_arn,
    "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/${var.console_role_name}",
  ])

  create_database_default_permissions {
    permissions = []
    principal   = "IAM_ALLOWED_PRINCIPALS"
  }

  create_table_default_permissions {
    permissions = []
    principal   = "IAM_ALLOWED_PRINCIPALS"
  }
}

# Hands the bucket to Lake Formation. Until this exists, Lake Formation has no
# say over the data underneath the table.
resource "aws_lakeformation_resource" "lake" {
  arn                     = aws_s3_bucket.lake.arn
  use_service_linked_role = true

  depends_on = [aws_lakeformation_data_lake_settings.this]
}

# ---------------------------------------------------------------------------
# The restricted analyst
# ---------------------------------------------------------------------------

# Trusts the account, not just the Terraform run role. The lab has to be
# queried as this principal from a console session and from a terminal, and
# neither of those is the role that created it. The role itself grants nothing
# beyond asking Athena a question -- Lake Formation decides what comes back.
data "aws_iam_policy_document" "analyst_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }
}

resource "aws_iam_role" "analyst" {
  name               = "week33-regional-hr"
  assume_role_policy = data.aws_iam_policy_document.analyst_assume.json
}

# Athena and Glue need IAM permission to be asked at all. What the analyst may
# SEE is decided by Lake Formation, not here -- that separation is the point.
data "aws_iam_policy_document" "analyst" {
  statement {
    sid = "RunQueries"
    actions = [
      "athena:StartQueryExecution",
      "athena:GetQueryExecution",
      "athena:GetQueryResults",
      "athena:GetWorkGroup",
      "athena:StopQueryExecution",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "ReadCatalogue"
    actions   = ["glue:GetDatabase", "glue:GetDatabases", "glue:GetTable", "glue:GetTables", "glue:GetPartitions"]
    resources = ["*"]
  }

  statement {
    sid       = "LakeFormationDecides"
    actions   = ["lakeformation:GetDataAccess"]
    resources = ["*"]
  }

  statement {
    sid       = "AthenaOutput"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:ListBucket", "s3:GetBucketLocation"]
    resources = [aws_s3_bucket.athena_results.arn, "${aws_s3_bucket.athena_results.arn}/*"]
  }
}

resource "aws_iam_role_policy" "analyst" {
  name   = "query-through-lake-formation"
  role   = aws_iam_role.analyst.id
  policy = data.aws_iam_policy_document.analyst.json
}

# ---------------------------------------------------------------------------
# The filter, and the grant that is supposed to enforce it
# ---------------------------------------------------------------------------

# Hide salary, and show only one region's people. Cell-level: a column
# restriction and a row restriction together.
resource "aws_lakeformation_data_cells_filter" "emea_no_salary" {
  table_data {
    database_name    = aws_glue_catalog_database.people.name
    table_catalog_id = data.aws_caller_identity.current.account_id
    table_name       = aws_glue_catalog_table.employees.name
    name             = "emea-no-salary"

    column_wildcard {
      excluded_column_names = ["salary"]
    }

    row_filter {
      filter_expression = "region='emea'"
    }
  }

  depends_on = [aws_lakeformation_resource.lake]
}

resource "aws_lakeformation_permissions" "analyst_select" {
  principal   = aws_iam_role.analyst.arn
  permissions = ["SELECT"]

  data_cells_filter {
    database_name    = aws_glue_catalog_database.people.name
    table_catalog_id = data.aws_caller_identity.current.account_id
    table_name       = aws_glue_catalog_table.employees.name
    name             = aws_lakeformation_data_cells_filter.emea_no_salary.table_data[0].name
  }
}

resource "aws_athena_workgroup" "lab" {
  name          = "week33"
  force_destroy = true

  configuration {
    enforce_workgroup_configuration = true

    result_configuration {
      output_location = "s3://${aws_s3_bucket.athena_results.id}/results/"
    }
  }
}
