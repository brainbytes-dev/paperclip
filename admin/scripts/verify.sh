#!/usr/bin/env bash
# Post-deploy checks for FIR-57: Access gates the admin host and workers.dev is off.
#   ADMIN_HOSTNAME=admin.example.com WORKERS_SUBDOMAIN=myacct ./scripts/verify.sh
set -uo pipefail

: "${ADMIN_HOSTNAME:?set ADMIN_HOSTNAME, e.g. admin.example.com}"
SCRIPT_NAME="${ADMIN_WORKER_NAME:-paperclip-admin}"
fail=0

echo "==> https://$ADMIN_HOSTNAME/ without a session must redirect to Access login"
loc="$(curl -sS -o /dev/null -w '%{http_code} %{redirect_url}' "https://$ADMIN_HOSTNAME/")"
case "$loc" in
  30[12]\ https://*.cloudflareaccess.com/*) echo "    ok ($loc)";;
  *) echo "!!  expected 302 to *.cloudflareaccess.com, got: $loc"; fail=1;;
esac

echo "==> Forged Cf-Access-Jwt-Assertion must not get through"
code="$(curl -sS -o /dev/null -w '%{http_code}' -H 'Cf-Access-Jwt-Assertion: forged' "https://$ADMIN_HOSTNAME/")"
if [ "$code" = "200" ]; then echo "!!  got 200 with a forged JWT"; fail=1; else echo "    ok ($code)"; fi

if [ -n "${WORKERS_SUBDOMAIN:-}" ]; then
  url="https://$SCRIPT_NAME.$WORKERS_SUBDOMAIN.workers.dev/"
  echo "==> $url must not serve the Worker"
  code="$(curl -sS -o /dev/null -w '%{http_code}' "$url" || echo 000)"
  case "$code" in
    200|30*) echo "!!  workers.dev responded $code — workers_dev is not disabled"; fail=1;;
    *) echo "    ok ($code)";;
  esac
else
  echo "--  WORKERS_SUBDOMAIN unset; skipping workers.dev check"
fi

exit $fail
