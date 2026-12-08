#!/usr/bin/env bash
# Uploads build/web/ (from build_web.sh) to the site bucket and clears
# CloudFront's cache. Needs AWS credentials and the two values Terraform
# outputs in infra/site:
#
#   BUCKET=$(terraform -chdir=infra/site output -raw bucket_name) \
#   DISTRIBUTION_ID=$(terraform -chdir=infra/site output -raw distribution_id) \
#   ./deploy_web.sh
set -euo pipefail
cd "$(dirname "$0")"

: "${BUCKET:?set BUCKET to the site bucket name}"
: "${DISTRIBUTION_ID:?set DISTRIBUTION_ID to the CloudFront distribution ID}"

DIR=build/web
[[ -f "$DIR/index.html" ]] || { echo "No $DIR/index.html; run ./build_web.sh first" >&2; exit 1; }

# File names aren't content-hashed, so browsers must check for a new copy on
# every load (max-age=0; unchanged files come back as a cheap 304). CloudFront
# may keep its copy for up to a year (s-maxage) because each deploy
# invalidates it below.
CACHE="public, max-age=0, s-maxage=31536000"

for f in "$DIR"/*; do
	name=$(basename "$f")
	# Set types explicitly rather than trusting the CLI's guess: browsers only
	# stream-compile wasm served as application/wasm.
	case "$name" in
		*.html) type="text/html; charset=utf-8" ;;
		*.js) type="text/javascript; charset=utf-8" ;;
		*.wasm) type="application/wasm" ;;
		*.webmanifest) type="application/manifest+json" ;;
		*.png) type="image/png" ;;
		*) echo "Don't know the content type for $name" >&2; exit 1 ;;
	esac
	aws s3 cp "$f" "s3://$BUCKET/$name" --content-type "$type" --cache-control "$CACHE" --no-progress
done

id=$(aws cloudfront create-invalidation --distribution-id "$DISTRIBUTION_ID" --paths "/*" \
	--query "Invalidation.Id" --output text)
# Wait so that when this script finishes, the new build is what's being served.
echo "Waiting for CloudFront invalidation $id (usually a minute or two)..."
aws cloudfront wait invalidation-completed --distribution-id "$DISTRIBUTION_ID" --id "$id"
echo "Deployed."
