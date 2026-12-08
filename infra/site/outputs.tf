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
