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

## Tearing down

`terraform destroy` in `infra/site` removes everything except the state bucket.
The bootstrap bucket has `prevent_destroy` set; remove that line first if you
really want it gone.

## Costs

For a hobby project this should stay well under $1/month: Route 53 charges
$0.50/month per hosted zone (which you already pay), ACM certificates are free,
and CloudFront and S3 usage at this size falls within or near the free tier.
Set `budget_alert_email` to get an email if that changes.
