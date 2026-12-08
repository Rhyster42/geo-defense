# Hosting on AWS

The web build is served from a private S3 bucket through CloudFront, on a
custom domain with an ACM certificate, all managed with Terraform.

```
browser ──HTTPS──> CloudFront (your domain, ACM cert) ──signed (OAC)──> private S3 bucket
                      ^
Route 53: A/AAAA alias records
```

- `bootstrap/`: one-time stack for the S3 bucket that stores Terraform state.
- `site/`: the site bucket, CloudFront, certificate, DNS records and an
  optional budget alert.

## Prerequisites

- Terraform 1.10 or newer.
- AWS CLI signed in (`aws login`) to an account with a Route 53 hosted zone
  for your domain.

## 1. Bootstrap the state bucket (once)

```sh
cd infra/bootstrap
terraform init
terraform apply
terraform output -raw backend_config > ../site/backend.hcl
```

This stack's own state is `infra/bootstrap/terraform.tfstate`. It's gitignored,
so keep it somewhere safe.

## 2. Create the site

```sh
cd infra/site
cp terraform.tfvars.example terraform.tfvars   # set domain_name, zone_name, etc.
terraform init -backend-config=backend.hcl
terraform plan
terraform apply
```

The first apply takes around 5–15 minutes. Most of that is ACM validating the
certificate and CloudFront deploying to its edge locations.

## 3. Deploy the game

From the repo root:

```sh
./build_web.sh
BUCKET=$(terraform -chdir=infra/site output -raw bucket_name) \
DISTRIBUTION_ID=$(terraform -chdir=infra/site output -raw distribution_id) \
./deploy_web.sh
```

Then open the `site_url` output. To check headers:

```sh
curl -sI https://YOUR_DOMAIN/index.wasm | grep -i -E 'content-type|cache-control|x-cache'
```

## Automated deploys (GitHub Actions)

Every push runs the `build-web` job in `.github/workflows/ci.yml`. A push to
`main` whose tests and web build pass also runs `deploy`, which:

1. Signs in to AWS as the `geo-defense-github-deploy` role (`site/github.tf`)
   using GitHub's OIDC token. No AWS keys are stored in GitHub.
2. Runs `deploy_web.sh` and waits for the CloudFront invalidation.
3. Smoke-tests the live site: each file must match the build byte for byte,
   and `index.wasm` must be served as `application/wasm`.

The role trusts only jobs in this repo's `production` environment, and that
environment accepts deploys only from `main`. A branch, pull request or fork
therefore can't get AWS credentials.

One-time setup, after `terraform apply` in `infra/site` has created the role.
Run these **from the repo root**: from anywhere else the `terraform -chdir`
step fails and the loop silently sets nothing.
`gh` needs a token that can manage environments: a fine-grained token with
**Administration** and **Environments** set to read and write, or a
`gh auth login` OAuth session. Otherwise these calls fail with HTTP 403. You
can also do all of this in the repo's Settings → Environments page.

```sh
REPO=Rhyster42/geo-defense

# The production environment, restricted to the main branch.
gh api -X PUT "repos/$REPO/environments/production" --input - <<'EOF'
{"deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
EOF
gh api -X POST "repos/$REPO/environments/production/deployment-branch-policies" -f name=main -f type=branch

# Its variables (role ARN, bucket, distribution, URL) from Terraform's outputs.
terraform -chdir=infra/site output -json github_environment_variables \
  | jq -r 'to_entries[] | "\(.key)\t\(.value)"' \
  | while IFS=$'\t' read -r name value; do gh variable set "$name" --env production --repo "$REPO" --body "$value"; done

# Check: should list 5 variables and the main branch rule.
gh variable list --env production --repo "$REPO"
gh api "repos/$REPO/environments/production/deployment-branch-policies" -q '.branch_policies[].name'
```

None of these values are secrets, so they're environment variables, not secrets.

## Tearing down

`terraform destroy` in `infra/site` removes everything except the state bucket.
The bootstrap bucket has `prevent_destroy` set; remove that line first if you
really want it gone.

## Costs

For a hobby project this should stay well under $1/month: Route 53 charges
$0.50/month per hosted zone (which you already pay), ACM certificates are free,
and CloudFront and S3 usage at this size falls within or near the free tier.
Set `budget_alert_email` to get an email if that changes.
