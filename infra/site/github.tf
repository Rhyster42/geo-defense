# Lets the GitHub Actions deploy job push to the site without stored AWS keys.
# The job gets a short-lived OIDC token from GitHub, and AWS exchanges it for
# temporary credentials for the role below, but only if the token says it
# came from this repo's production environment.

# How the repo identifies itself in its OIDC tokens' `sub` claim. This repo
# uses GitHub's immutable form, which includes the owner and repo IDs, so a
# different repo later created under the same name can't match. Look it up with:
#   gh api repos/OWNER/REPO/actions/oidc/customization/sub -q .sub_claim_prefix
variable "github_subject_prefix" {
  description = "Prefix of the OIDC sub claim for the repo allowed to deploy."
  type        = string
  default     = "repo:Rhyster42@189198141/geo-defense@1485234287"
}

variable "github_environment" {
  description = "GitHub Environment the deploy job runs in. Restrict it to main in the repo settings."
  type        = string
  default     = "production"
}

# Only one provider per URL can exist in an AWS account. If another project
# already created it, import it instead: terraform import
# aws_iam_openid_connect_provider.github arn:aws:iam::ACCOUNT:oidc-provider/token.actions.githubusercontent.com
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "github_deploy_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    # A job's token carries this subject only when the job runs in the given
    # environment, so branches, pull requests and forks can't assume the role.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["${var.github_subject_prefix}:environment:${var.github_environment}"]
    }
  }
}

resource "aws_iam_role" "github_deploy" {
  name                 = "geo-defense-github-deploy"
  description          = "GitHub Actions deploys of the geo-defense web build"
  assume_role_policy   = data.aws_iam_policy_document.github_deploy_trust.json
  max_session_duration = 3600
}

# Exactly what deploy_web.sh does, and nothing else.
data "aws_iam_policy_document" "github_deploy" {
  statement {
    sid       = "UploadSite"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.site.arn}/*"]
  }

  statement {
    sid       = "InvalidateCache"
    actions   = ["cloudfront:CreateInvalidation", "cloudfront:GetInvalidation"]
    resources = [aws_cloudfront_distribution.site.arn]
  }
}

resource "aws_iam_role_policy" "github_deploy" {
  name   = "deploy-site"
  role   = aws_iam_role.github_deploy.id
  policy = data.aws_iam_policy_document.github_deploy.json
}
