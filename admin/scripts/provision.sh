#!/usr/bin/env bash
# Provision Cloudflare resources for the Paperclip admin Worker (FIR-57).
# Idempotent: safe to re-run. Requires `npx wrangler login` (or CLOUDFLARE_API_TOKEN
# + CLOUDFLARE_ACCOUNT_ID) with D1 Edit, R2 Edit and Workers Scripts Edit.
#
# This script does NOT create the Access application or policy — do that first
# (admin/README.md, step 1) so the hostname is protected before the Worker exists.
set -euo pipefail

cd "$(dirname "$0")/.."

DB_NAME="${ADMIN_D1_NAME:-paperclip-admin}"
BUCKET="${ADMIN_R2_BUCKET:-paperclip-admin-private}"
WRANGLER="${WRANGLER:-npx --yes wrangler@4}"

echo "==> D1: $DB_NAME"
if $WRANGLER d1 list --json | grep -q "\"name\": *\"$DB_NAME\""; then
  echo "    exists"
else
  $WRANGLER d1 create "$DB_NAME"
fi
DB_ID="$($WRANGLER d1 info "$DB_NAME" --json | sed -n 's/.*"uuid": *"\([^"]*\)".*/\1/p' | head -n1)"
echo "    database_id = $DB_ID  (put this in wrangler.toml)"

echo "==> R2: $BUCKET (private)"
if $WRANGLER r2 bucket list | grep -q "^name: *$BUCKET\$"; then
  echo "    exists"
else
  $WRANGLER r2 bucket create "$BUCKET"
fi
# Make sure the public r2.dev URL is off. No custom domain is ever attached.
$WRANGLER r2 bucket dev-url disable "$BUCKET" --force >/dev/null 2>&1 || true
$WRANGLER r2 bucket dev-url get "$BUCKET" || true
if $WRANGLER r2 bucket domain list "$BUCKET" 2>/dev/null | grep -q "domain:"; then
  echo "!!  $BUCKET has a custom domain attached — remove it; the bucket must stay private." >&2
  exit 1
fi

echo "==> D1 migrations"
if [ ! -f migrations/0001_init.sql ]; then
  echo "!!  admin/migrations/0001_init.sql not found (ships with FIR-52). Skipping apply." >&2
elif grep -q '00000000-0000-0000-0000-000000000000' wrangler.toml; then
  echo "!!  wrangler.toml still has the placeholder database_id. Set it to $DB_ID and re-run." >&2
  exit 1
else
  $WRANGLER d1 migrations apply "$DB_NAME" --remote
fi

cat <<NEXT

Next:
  1. Set Access values as Worker secrets (no secrets in repo):
       $WRANGLER secret put ACCESS_TEAM_DOMAIN
       $WRANGLER secret put ACCESS_AUD
  2. Deploy (creates the admin. custom-domain DNS record, workers.dev stays off):
       $WRANGLER deploy
  3. Verify:  ADMIN_HOSTNAME=admin.<zone> WORKERS_SUBDOMAIN=<sub> scripts/verify.sh
NEXT
