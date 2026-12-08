# One-time setup: the S3 bucket that holds Terraform state for infra/site.
#
# This stack's own state stays local (terraform.tfstate in this folder,
# gitignored). Keep that file; if it's lost, `terraform import` the bucket.

terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "aws_region" {
  description = "Region for the state bucket. Use the same one as infra/site."
  type        = string
  default     = "us-east-1"
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = "geo-defense"
      ManagedBy = "terraform"
    }
  }
}

data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "tfstate" {
  # Bucket names are global; the account ID keeps this one unique.
  bucket = "geo-defense-tfstate-${data.aws_caller_identity.current.account_id}"

  # Losing state means Terraform forgets what it manages.
  lifecycle {
    prevent_destroy = true
  }
}

# Every state write is kept, so a bad apply can be rolled back.
resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

output "state_bucket" {
  value = aws_s3_bucket.tfstate.bucket
}

# Write this to infra/site/backend.hcl (see infra/README.md).
output "backend_config" {
  value = <<-EOT
    bucket = "${aws_s3_bucket.tfstate.bucket}"
    region = "${var.aws_region}"
  EOT
}
