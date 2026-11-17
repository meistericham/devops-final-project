# Phase 0 — Terraform state backend (S3, no DynamoDB: Terraform >= 1.10 supports
# native S3 state locking via `use_lockfile`).
#
# Chicken-and-egg: this stack cannot hold its own state, so it stays on local
# state (`terraform/backend/terraform.tfstate`) which is gitignored. Run it once.
#
#   cd terraform/backend
#   terraform init && terraform apply
#   terraform output -raw bucket_name    # -> paste into terraform/main.tf backend block

terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.60"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = var.project
      ManagedBy = "terraform"
      Component = "tfstate"
    }
  }
}

variable "region" {
  type    = string
  default = "ap-southeast-1"
}

variable "project" {
  type    = string
  default = "devops"
}

variable "owner" {
  type    = string
  default = "hisyam"
}

resource "aws_s3_bucket" "state" {
  bucket = "${var.project}-bootcamp-terraform-${var.owner}"

  # Short-lived training account: allow `terraform destroy`.
  force_destroy = true
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# State history is useful for a day, not forever.
resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    id     = "expire-noncurrent-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = 30
    }
  }
}

output "bucket_name" {
  value = aws_s3_bucket.state.id
}

output "region" {
  value = var.region
}
