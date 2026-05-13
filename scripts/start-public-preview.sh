#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKEND_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
STORE_DIR="${STORE_DIR:-$(cd "$BACKEND_DIR/../MedusaMa" && pwd)}"

BACKEND_TUNNEL_CONTAINER="${BACKEND_TUNNEL_CONTAINER:-medusama-public-backend-tunnel}"
STOREFRONT_TUNNEL_CONTAINER="${STOREFRONT_TUNNEL_CONTAINER:-medusama-public-storefront-tunnel}"
STOREFRONT_CONTAINER="${STOREFRONT_CONTAINER:-medusama-storefront}"
POSTGRES_CONTAINER="${POSTGRES_CONTAINER:-medusama-selfhost-postgres}"
POSTGRES_USER="${POSTGRES_USER:-medusa}"
POSTGRES_DB="${POSTGRES_DB:-medusama}"
CLOUDFLARED_PROTOCOL="${CLOUDFLARED_PROTOCOL:-http2}"
STOREFRONT_BACKEND_INTERNAL_URL="${STOREFRONT_BACKEND_INTERNAL_URL:-http://host.docker.internal:9001}"

cd "$BACKEND_DIR"

publishable_key() {
  docker exec "$POSTGRES_CONTAINER" psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc \
    "select token from api_key where type='publishable' order by created_at desc limit 1;" |
    tr -d '[:space:]'
}

wait_for_cloudflared_url() {
  local container="$1"
  local url=""

  for _ in $(seq 1 90); do
    url="$(
      docker logs "$container" 2>&1 |
        sed -nE 's/.*(https:\/\/[a-zA-Z0-9-]+\.trycloudflare\.com).*/\1/p' |
        tail -n 1
    )"

    if [ -n "$url" ]; then
      printf '%s\n' "$url"
      return 0
    fi

    sleep 1
  done

  docker logs "$container" >&2 || true
  echo "Timed out waiting for Cloudflare quick tunnel URL from $container." >&2
  return 1
}

start_quick_tunnel() {
  local container="$1"
  local origin="$2"

  docker rm -f "$container" >/dev/null 2>&1 || true
  docker run -d \
    --name "$container" \
    --restart unless-stopped \
    cloudflare/cloudflared:latest \
    tunnel --no-autoupdate --protocol "$CLOUDFLARED_PROTOCOL" --url "$origin" >/dev/null

  wait_for_cloudflared_url "$container"
}

wait_for_url() {
  local url="$1"

  for _ in $(seq 1 90); do
    if curl -fsS "$url" >/dev/null; then
      return 0
    fi
    sleep 1
  done

  echo "Timed out waiting for $url" >&2
  return 1
}

echo "Ensuring local backend services are running..."
docker compose up -d postgres redis medusa-server medusa-worker
wait_for_url "http://localhost:9001/health"

PUBLISHABLE_KEY="${PUBLISHABLE_KEY:-$(publishable_key)}"
if [ -z "$PUBLISHABLE_KEY" ]; then
  echo "No publishable API key found. Run the setup profile first." >&2
  exit 1
fi

echo "Starting Cloudflare quick tunnel for the backend..."
BACKEND_PUBLIC_URL="$(start_quick_tunnel "$BACKEND_TUNNEL_CONTAINER" "http://host.docker.internal:9001")"

echo "Starting Cloudflare quick tunnel for the storefront..."
STOREFRONT_PUBLIC_URL="$(start_quick_tunnel "$STOREFRONT_TUNNEL_CONTAINER" "http://host.docker.internal:8001")"

export STORE_CORS="http://localhost:8001,http://localhost:8000,${STOREFRONT_PUBLIC_URL}"
export ADMIN_CORS="http://localhost:9001,http://localhost:5173,${BACKEND_PUBLIC_URL}"
export AUTH_CORS="http://localhost:9001,http://localhost:5173,http://localhost:8001,http://localhost:8000,${BACKEND_PUBLIC_URL},${STOREFRONT_PUBLIC_URL}"

echo "Restarting Medusa server/worker with public preview CORS..."
docker compose -f docker-compose.yml -f docker-compose.public-preview.yml up -d medusa-server medusa-worker
wait_for_url "http://localhost:9001/health"

echo "Restarting storefront with public backend URL..."
docker rm -f "$STOREFRONT_CONTAINER" >/dev/null 2>&1 || true
docker run -d \
  --name "$STOREFRONT_CONTAINER" \
  --restart unless-stopped \
  -p 8001:8001 \
  -v "$STORE_DIR:/app" \
  -w /app \
  -e MEDUSA_BACKEND_URL="$STOREFRONT_BACKEND_INTERNAL_URL" \
  -e NEXT_PUBLIC_BASE_URL="$STOREFRONT_PUBLIC_URL" \
  -e NEXT_PUBLIC_MEDUSA_PUBLISHABLE_KEY="$PUBLISHABLE_KEY" \
  -e NEXT_PUBLIC_DEFAULT_REGION=us \
  node:20-bookworm \
  bash -lc 'corepack enable && yarn install && ./node_modules/.bin/next dev --turbopack -p 8001 -H 0.0.0.0' >/dev/null

wait_for_url "http://localhost:8001/us/store"

cat > "$BACKEND_DIR/.public-preview.env" <<EOF
BACKEND_PUBLIC_URL=$BACKEND_PUBLIC_URL
STOREFRONT_PUBLIC_URL=$STOREFRONT_PUBLIC_URL
STOREFRONT_BACKEND_INTERNAL_URL=$STOREFRONT_BACKEND_INTERNAL_URL
PUBLISHABLE_KEY=$PUBLISHABLE_KEY
STORE_CORS=$STORE_CORS
ADMIN_CORS=$ADMIN_CORS
AUTH_CORS=$AUTH_CORS
EOF

echo "Verifying public backend API..."
curl -fsS "$BACKEND_PUBLIC_URL/health" >/dev/null
curl -fsS -H "x-publishable-api-key: $PUBLISHABLE_KEY" "$BACKEND_PUBLIC_URL/store/products" |
  node -e "let s='';process.stdin.on('data',d=>s+=d);process.stdin.on('end',()=>{const j=JSON.parse(s); if(!j.products?.length) process.exit(1); console.log('Products: ' + j.products.map(p=>p.title).join(', '))})"

echo
echo "Public preview is running:"
echo "Storefront: $STOREFRONT_PUBLIC_URL/us/store"
echo "Backend health: $BACKEND_PUBLIC_URL/health"
echo "Admin: $BACKEND_PUBLIC_URL/app"
echo
echo "Saved these values to $BACKEND_DIR/.public-preview.env"
