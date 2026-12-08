output "site_url" {
  value = "https://${var.domain_name}"
}

# deploy_web.sh needs these two.
output "bucket_name" {
  value = aws_s3_bucket.site.bucket
}

output "distribution_id" {
  value = aws_cloudfront_distribution.site.id
}

# Works before DNS has propagated, useful for a first check.
output "cloudfront_domain" {
  value = aws_cloudfront_distribution.site.domain_name
}

# Variables for the GitHub production environment that the deploy job reads
# (see "Automated deploys" in infra/README.md).
output "github_environment_variables" {
  value = {
    AWS_ROLE_ARN    = aws_iam_role.github_deploy.arn
    AWS_REGION      = var.aws_region
    SITE_BUCKET     = aws_s3_bucket.site.bucket
    DISTRIBUTION_ID = aws_cloudfront_distribution.site.id
    SITE_URL        = "https://${var.domain_name}"
  }
}
