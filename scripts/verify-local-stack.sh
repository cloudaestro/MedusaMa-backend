#!/usr/bin/env sh
set -eu

BACKEND_URL="${BACKEND_URL:-http://localhost:9001}"
POSTGRES_CONTAINER="${POSTGRES_CONTAINER:-medusama-selfhost-postgres}"
POSTGRES_USER="${POSTGRES_USER:-medusa}"
POSTGRES_DB="${POSTGRES_DB:-medusama}"

PUBLISHABLE_KEY="${PUBLISHABLE_KEY:-$(docker exec "$POSTGRES_CONTAINER" psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc "select token from api_key where type='publishable' order by created_at desc limit 1;" | tr -d '[:space:]')}"

if [ -z "$PUBLISHABLE_KEY" ]; then
  echo "No publishable key found. Run the setup profile first." >&2
  exit 1
fi

echo "Checking backend health..."
curl -fsS "$BACKEND_URL/health" >/dev/null

echo "Checking store products..."
curl -fsS -H "x-publishable-api-key: $PUBLISHABLE_KEY" "$BACKEND_URL/store/products" |
  node -e "let s='';process.stdin.on('data',d=>s+=d);process.stdin.on('end',()=>{const j=JSON.parse(s); if(!j.products?.length) process.exit(1); console.log(j.products.map(p=>p.title).join(', '))})"

echo "Checking regions..."
curl -fsS -H "x-publishable-api-key: $PUBLISHABLE_KEY" "$BACKEND_URL/store/regions" |
  node -e "let s='';process.stdin.on('data',d=>s+=d);process.stdin.on('end',()=>{const j=JSON.parse(s); if(!j.regions?.length) process.exit(1); console.log(j.regions.map(r=>r.name + '/' + r.currency_code).join(', '))})"

echo "Checking categories..."
curl -fsS -H "x-publishable-api-key: $PUBLISHABLE_KEY" "$BACKEND_URL/store/product-categories" |
  node -e "let s='';process.stdin.on('data',d=>s+=d);process.stdin.on('end',()=>{const j=JSON.parse(s); if(!j.product_categories?.length) process.exit(1); console.log(j.product_categories.map(c=>c.name).join(', '))})"

echo "Checking worker Admin is disabled internally..."
docker exec medusama-selfhost-worker node -e "fetch('http://localhost:9000/app').then((r)=>process.exit(r.status === 404 ? 0 : 1)).catch(()=>process.exit(1))"

echo "Local stack verification passed."
