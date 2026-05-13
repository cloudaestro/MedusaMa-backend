# MedusaMa Production Status

Last checked: 2026-05-13

## Current local status

- Backend stack is healthy locally at `http://localhost:9001`.
- Storefront preview is healthy locally at `http://localhost:8001`.
- Permanent Cloudflare Workers storefront is live at `https://medusama-storefront.just4myacademic.workers.dev/us/store`.
- Store API checkout works with the seeded `pp_system_default` provider.
- Storefront build and strict TypeScript checks pass after the variant/cart fixes in `../MedusaMa`.
- Temporary Cloudflare Quick Tunnel public preview tooling is available via `scripts/start-public-preview.sh`.
- The local Admin password was rotated for the public preview; do not reuse it for permanent production.

## Chrome account findings

Cloudflare:

- Account access is available in Chrome.
- `basehatch.com` exists in the Cloudflare account, but Cloudflare shows `Invalid nameservers`.
- R2 is not enabled yet; the dashboard is at the R2 subscription/enable step.
- Tunnel setup is available, but creating a tunnel or token would be an external account change.

Stripe:

- Dashboard access is available in Chrome.
- The account is currently being viewed in sandbox/test mode.
- Stripe shows `Verify your business`, so live readiness is not complete.
- Existing webhook destinations point to other Supabase functions, not this Medusa backend.
- Creating a Medusa webhook endpoint or revealing/copying keys would be an external account/security change.

## Production blockers

These must be resolved before public launch:

- Activate a Cloudflare-managed domain by fixing nameservers at the registrar.
- Choose final production hostnames:
  - Storefront, for example `https://shop.basehatch.com`
  - Medusa API/Admin, for example `https://api.basehatch.com`
  - Media/R2, for example `https://media.basehatch.com`
- Enable Cloudflare R2 and create a bucket plus S3 API token.
- Create a Cloudflare Tunnel or DNS/proxy records pointing at the production host.
- Verify the Stripe business account and switch to live mode.
- Create a Stripe webhook endpoint for `https://api.<domain>/hooks/payment/stripe_stripe`.
- Rotate all secrets and replace local admin credentials.
- Choose and provision the real production compute host for the backend server, backend worker, Postgres, Redis, and optional cloudflared connector.
- Replace the current preview backend tunnel used by the Workers deployment with a permanent backend URL.

For the current no-domain preview, `scripts/start-public-preview.sh` uses temporary
`trycloudflare.com` hostnames instead of the blocked final-domain work.

## Safe files added for production

- `apps/backend/.env.production.template`
- `docker-compose.production.yml`
- `scripts/verify-local-stack.sh`
- `../MedusaMa/.env.production.template`

## Launch sequence after blockers are resolved

1. Copy `apps/backend/.env.production.template` to `apps/backend/.env.production` on the production host.
2. Fill real domains, secrets, Stripe live keys, R2 values, and optional Cloudflare Tunnel token.
3. Run:

   ```sh
   docker compose --env-file apps/backend/.env.production -f docker-compose.production.yml build
   docker compose --env-file apps/backend/.env.production -f docker-compose.production.yml --profile setup run --rm medusa-migrate
   docker compose --env-file apps/backend/.env.production -f docker-compose.production.yml --profile setup run --rm medusa-admin-user
   docker compose --env-file apps/backend/.env.production -f docker-compose.production.yml up -d medusa-server medusa-worker
   ```

4. If using Cloudflare Tunnel, add the tunnel profile:

   ```sh
   docker compose --env-file apps/backend/.env.production -f docker-compose.production.yml --profile cloudflare-tunnel up -d cloudflared
   ```

5. Update the storefront with values from `../MedusaMa/.env.production.template`.
6. Run `scripts/verify-local-stack.sh` against the backend host, then complete a Stripe test/live payment depending on launch mode.
