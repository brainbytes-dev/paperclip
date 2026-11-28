# Paperclip Admin — Cloudflare provisioning

Infrastructure for the admin Worker built in FIR-52. This directory has the
Cloudflare config (`wrangler.toml`), env docs (`.dev.vars.example`) and
provisioning/verification scripts. The Worker source (`src/`) and
`migrations/0001_init.sql` ship with FIR-52.

## Security model

| Surface | State |
| --- | --- |
| `admin.<zone>` | The only entry point. Proxied custom domain, gated by a Cloudflare Access app with an **MFA-required** policy |
| `*.workers.dev` | **Disabled** (`workers_dev = false`) |
| Preview URLs | **Disabled** (`preview_urls = false`) |
| D1 `paperclip-admin` | Bound as `DB`. Reachable only through the Worker |
| R2 `paperclip-admin-private` | Bound as `ADMIN_BUCKET`. **No r2.dev URL, no custom domain** |
| Secrets | None in the repo. Access team domain and AUD tag are Worker secrets |

The Worker should also check the `Cf-Access-Jwt-Assertion` header against
`ACCESS_TEAM_DOMAIN/cdn-cgi/access/certs`, with `aud == ACCESS_AUD`, as a
second layer of defense. That check is part of FIR-52's code.

## Prerequisites

- Cloudflare account with the target zone (replace `example.com` below and in `wrangler.toml`)
- Zero Trust enabled (free plan is fine) with an identity provider configured
- `npx wrangler login`, or `CLOUDFLARE_API_TOKEN` + `CLOUDFLARE_ACCOUNT_ID` with:
  Workers Scripts Edit, D1 Edit, Workers R2 Storage Edit, Zone → Workers Routes Edit, DNS Edit

## Steps

Do these in order. Access goes first, so the hostname is protected before anything serves on it.

### 1. Access application and MFA policy (dashboard)

1. Zero Trust → **Access → Applications → Add an application → Self-hosted**.
2. Name: `Paperclip Admin`. Session duration: `8h` or shorter.
3. Public hostname: subdomain `admin`, domain `<zone>`, path empty (covers the whole host).
   Don't add any extra hostnames, paths or **Bypass** policies.
4. Policy `Admins — MFA`, action **Allow**:
   - **Include**: Emails (or an Access Group) listing the admin operators.
   - **Require**: *Authentication Method* → `mfa`.
     (If your IdP doesn't send `amr`, require an IdP group that enforces MFA, or use a WARP/device-posture rule.)
5. Save. Under **Overview**, copy the **Application Audience (AUD) tag**.
6. The team domain is `https://<team>.cloudflareaccess.com`
   (Zero Trust → Settings → Custom Pages / Team domain).

Keep both values out of the repo. They're set as secrets in step 4.

### 2. D1 and R2

```bash
cd admin
./scripts/provision.sh
```

This creates the D1 database `paperclip-admin` and the R2 bucket
`paperclip-admin-private`, turns off the bucket's r2.dev URL, and fails if the
bucket has a custom domain. It's safe to re-run.

Copy the printed `database_id` into `wrangler.toml`.

### 3. Apply migrations

Once `migrations/0001_init.sql` exists (FIR-52) and `database_id` is set, re-run
`./scripts/provision.sh`, or apply the migrations directly:

```bash
npx wrangler d1 migrations apply paperclip-admin --remote
```

### 4. Access secrets

```bash
npx wrangler secret put ACCESS_TEAM_DOMAIN   # https://<team>.cloudflareaccess.com
npx wrangler secret put ACCESS_AUD           # AUD tag from step 1
```

For local `wrangler dev`, copy `.dev.vars.example` to `.dev.vars`, which is gitignored.

### 5. Deploy and DNS

```bash
npx wrangler deploy
```

`routes = [{ pattern = "admin.<zone>", custom_domain = true }]` makes Cloudflare
create the proxied DNS record for `admin.<zone>` and the certificate. Don't
create a separate A/AAAA/CNAME for `admin` by hand. If one already exists,
delete it first, or the custom-domain attach will fail.

`workers_dev = false` removes the `paperclip-admin.<sub>.workers.dev` route on
deploy. To double-check, open Workers & Pages → `paperclip-admin` →
Settings → Domains & Routes. `workers.dev` and Preview URLs should both be **Disabled**.

### 6. Verify

```bash
ADMIN_HOSTNAME=admin.<zone> WORKERS_SUBDOMAIN=<account-sub> ./scripts/verify.sh
```

The script checks that:

- an unauthenticated request to `admin.<zone>` redirects (302) to `*.cloudflareaccess.com`
- a forged `Cf-Access-Jwt-Assertion` header doesn't get a 200
- the workers.dev URL doesn't serve the Worker

Then sign in manually through the browser and confirm the MFA prompt appears.

## Config reference

| Name | Kind | Where it's set |
| --- | --- | --- |
| `DB` | D1 binding | `wrangler.toml` (`database_id` per account) |
| `ADMIN_BUCKET` | R2 binding | `wrangler.toml` |
| `ACCESS_TEAM_DOMAIN` | secret | `wrangler secret put` / `.dev.vars` |
| `ACCESS_AUD` | secret | `wrangler secret put` / `.dev.vars` |

## Teardown

```bash
npx wrangler delete paperclip-admin
npx wrangler d1 delete paperclip-admin
npx wrangler r2 bucket delete paperclip-admin-private   # bucket must be empty
```

Then delete the `Paperclip Admin` Access application. Removing the Worker
also removes the custom-domain DNS record.
