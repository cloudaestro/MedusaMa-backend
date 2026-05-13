# MedusaMa Self-Hosted Stack

This backend is a Dockerized Medusa v2 application for the MedusaMa storefront.

## Local URLs

- Storefront: http://localhost:8001/us/store
- Backend health: http://localhost:9001/health
- Medusa API/Admin host: http://localhost:9001
- Medusa Admin UI: http://localhost:9001/app
- Postgres: localhost:5434
- Redis: localhost:6380

## Local admin

- Email: `admin@medusama.local`
- Password: set locally in `apps/backend/.env.selfhost`

Rotate this email and password again before a permanent production deployment.

## Architecture

Production uses two Medusa application containers built from the same image:

- `medusa-server`: `MEDUSA_WORKER_MODE=server`, `DISABLE_MEDUSA_ADMIN=false`; handles Store/Admin APIs and serves `/app`.
- `medusa-worker`: `MEDUSA_WORKER_MODE=worker`, `DISABLE_MEDUSA_ADMIN=true`; processes subscribers, scheduled jobs, and background workflow work.

Postgres and Redis are persistent Docker volumes. Redis backs Medusa sessions, event bus, workflow engine, and locking.

## First-time setup

Create a local env file first:

```sh
cp apps/backend/.env.selfhost.example apps/backend/.env.selfhost
```

Then replace the local admin password and secrets before starting the stack.

```sh
docker compose build
docker compose up -d postgres redis
docker compose --profile setup run --rm medusa-setup
docker compose up -d medusa-server medusa-worker
```

The setup container runs `db:migrate --execute-safe-links`, syncs links, executes migration scripts including the initial seed, and creates the local admin user from `apps/backend/.env.selfhost`.
It calls the Medusa CLI directly with Node because the production image runs from the built `.medusa/server` directory, outside the Yarn workspace boundary.

## Normal start/stop

```sh
docker compose up -d
docker compose down
```

## Clean reset

This deletes local database and Redis volumes, then recreates them from scratch:

```sh
docker compose down -v
docker compose build
docker compose up -d postgres redis
docker compose --profile setup run --rm medusa-setup
docker compose up -d medusa-server medusa-worker
```

After a clean reset, fetch the current publishable API key and copy it into `../MedusaMa/.env.local`:

```sh
curl -s -H "Authorization: Bearer <admin-token>" http://localhost:9001/admin/api-keys
```

The current local seeded publishable key is:

```sh
pk_f8432664817b86fb0980c7ffe9916d90a15a1bc4064eaef79df63931d2d75eff
```

## Storefront wiring

The storefront in `../MedusaMa` is configured for:

```sh
MEDUSA_BACKEND_URL=http://localhost:9001
NEXT_PUBLIC_MEDUSA_PUBLISHABLE_KEY=pk_f8432664817b86fb0980c7ffe9916d90a15a1bc4064eaef79df63931d2d75eff
NEXT_PUBLIC_BASE_URL=http://localhost:8001
NEXT_PUBLIC_DEFAULT_REGION=us
```

For production, replace localhost URLs with real domains and update `STORE_CORS`, `ADMIN_CORS`, and `AUTH_CORS`.

## Verification

```sh
docker compose ps
docker compose logs --tail=100 medusa-server
docker compose logs --tail=100 medusa-worker
curl -i http://localhost:9001/health
curl -H "x-publishable-api-key: <publishable-key>" http://localhost:9001/store/products
curl -H "x-publishable-api-key: <publishable-key>" http://localhost:9001/store/regions
curl -H "x-publishable-api-key: <publishable-key>" http://localhost:9001/store/product-categories
```

Then open:

- http://localhost:8001/us/store and confirm products render.
- http://localhost:9001/app and log in as the local admin.

You can also run the local verification script:

```sh
scripts/verify-local-stack.sh
```

## Temporary public preview

For a no-domain public preview, use Cloudflare Quick Tunnels. This creates temporary
`trycloudflare.com` URLs for the storefront and backend, restarts Medusa with the
generated CORS origins, restarts the storefront with the public backend URL, and
saves the active URLs to `.public-preview.env`.

```sh
scripts/start-public-preview.sh
```

The script prints:

- Storefront: `https://<temporary>.trycloudflare.com/us/store`
- Backend health: `https://<temporary>.trycloudflare.com/health`
- Admin: `https://<temporary>.trycloudflare.com/app`

Quick Tunnel URLs are temporary and can change when the tunnel containers are
recreated. Use the production Compose file and a real Cloudflare Tunnel/DNS
hostname when `basehatch.com` nameservers and final hostnames are ready.

The storefront container uses `http://host.docker.internal:9001` for its
server-side Medusa API calls during public preview, while the separate backend
tunnel exposes Admin/API directly for browser checks.

## Production checklist

Before public launch:

- Set real domains, for example `https://shop.example.com` for the storefront and `https://api.example.com` for Medusa.
- Replace `STORE_CORS`, `ADMIN_CORS`, and `AUTH_CORS` with exact HTTPS origins.
- Generate new `JWT_SECRET`, `COOKIE_SECRET`, and `REVALIDATE_SECRET`; do not reuse local values.
- Change the default admin user and remove the local password from shared deployment configs.
- Replace Postgres and Redis passwords, restrict network access, and enable provider-level backups.
- Run `yarn workspace @dtc/backend predeploy` or `medusa db:migrate` before each backend rollout.
- Deploy separate server and worker instances with the same image but different `MEDUSA_WORKER_MODE` and `DISABLE_MEDUSA_ADMIN`.
- Keep the server instance publicly reachable; keep Postgres, Redis, and the worker private.
- Set up monitoring, log retention, uptime checks for `/health`, and error alerts.
- Create a tested Postgres restore procedure, not just a backup schedule.

Production templates are included:

- `apps/backend/.env.production.template`
- `docker-compose.production.yml`
- `../MedusaMa/.env.production.template`

The current account-specific production status is tracked in `PRODUCTION_STATUS.md`.

## Stripe

Stripe is wired conditionally. If `STRIPE_API_KEY` is present, the backend registers the Medusa Stripe payment provider with id `stripe`, which creates provider id `pp_stripe_stripe`. The seed includes `pp_stripe_stripe` in the US region only when Stripe is enabled.

Required production values:

```sh
STRIPE_API_KEY=sk_live_...
STRIPE_WEBHOOK_SECRET=whsec_...
STRIPE_CAPTURE=false
STRIPE_AUTOMATIC_PAYMENT_METHODS=false
```

Storefront value:

```sh
NEXT_PUBLIC_STRIPE_KEY=pk_live_...
```

Create a Stripe webhook endpoint for:

```sh
https://api.example.com/hooks/payment/stripe_stripe
```

Subscribe it to:

- `payment_intent.amount_capturable_updated`
- `payment_intent.succeeded`
- `payment_intent.payment_failed`
- `payment_intent.partially_funded`

Stripe local/live mode, API version, webhook retries, logging, and key rotation must be checked in the Stripe Dashboard before launch.

## Cloudflare

Recommended Cloudflare use:

- DNS and proxy/WAF in front of the storefront and Medusa server domains.
- R2 as the S3-compatible production file provider for product/admin uploads.
- Optional Tunnel only if the origin host is stable and intentionally managed; a VM/container platform with private networking is cleaner for production.

For Cloudflare R2, set:

```sh
S3_FILE_URL=https://media.example.com
S3_ACCESS_KEY_ID=<r2-access-key-id>
S3_SECRET_ACCESS_KEY=<r2-secret-access-key>
S3_REGION=auto
S3_BUCKET=<bucket-name>
S3_ENDPOINT=https://<ACCOUNT_ID>.r2.cloudflarestorage.com
S3_PREFIX=medusa
```

Cloudflare R2 also needs an R2 API token with bucket read/write permissions and a public bucket URL or custom domain for `S3_FILE_URL`.

## Troubleshooting

- If migrations appear stuck immediately after `mikro_orm_migrations`, check that `DATABASE_URL` includes `?sslmode=disable` for local Docker Postgres and that `databaseDriverOptions.connection.ssl` is false.
- Use Docker-based Node execution for this repo locally; native macOS SWC binaries previously hit signing/runtime failures.
- If the storefront shows no products after a clean reset, refresh `NEXT_PUBLIC_MEDUSA_PUBLISHABLE_KEY` in `../MedusaMa/.env.local`.
- If `/app` works on the server but not the worker, that is expected; Admin is disabled on `medusa-worker`.
