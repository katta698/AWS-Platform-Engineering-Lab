terraform {
  required_version = ">= 1.9"
  required_providers {
    # Ops Agent resources are Cloud Control only - there is no aws_ equivalent.
    # 1.98.0 is the floor for awscc_devopsagent_asset and _trigger.
    awscc = {
      source  = "hashicorp/awscc"
      version = ">= 1.98.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.0"
    }
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region
}

provider "awscc" {
  region = var.region
}
