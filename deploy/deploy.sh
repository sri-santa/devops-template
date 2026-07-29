#!/usr/bin/env bash
# Run this ON the Ubuntu box, from anywhere (it cd's to the repo root itself).
#
# Usage:
#   ./deploy/deploy.sh dev
#   ./deploy/deploy.sh staging ghcr.io/OWNER/webapp:staging-abc1234
#   WEBAPP_IMAGE=ghcr.io/OWNER/webapp:prod-abc1234 ./deploy/deploy.sh prod
#
# dev builds locally from source; staging/prod pull a pre-built image from
# GHCR (never built on the box), so what runs is exactly what CI produced.
# If the image is private, `docker login ghcr.io` first.

set -euo pipefail

ENVIRONMENT="${1:-}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

case "$ENVIRONMENT" in
dev | development)
  COMPOSE_FILES=(-f docker-compose.yml -f docker-compose.dev.yml)
  PORT=3000
  ;;
staging)
  COMPOSE_FILES=(-f docker-compose.yml -f docker-compose.staging.yml)
  PORT=3001
  ;;
prod | production)
  COMPOSE_FILES=(-f docker-compose.yml -f docker-compose.prod.yml)
  PORT=3002
  ;;
*)
  echo "Usage: $0 <dev|staging|prod> [image]" >&2
  exit 1
  ;;
esac

if [[ -n "${2:-}" ]]; then
  export WEBAPP_IMAGE="$2"
fi

echo "==> Deploying '$ENVIRONMENT'${WEBAPP_IMAGE:+ (image: $WEBAPP_IMAGE)}"

if [[ "$ENVIRONMENT" == "dev" || "$ENVIRONMENT" == "development" ]]; then
  docker compose "${COMPOSE_FILES[@]}" build
else
  docker compose "${COMPOSE_FILES[@]}" pull
fi

docker compose "${COMPOSE_FILES[@]}" up -d --remove-orphans

echo "==> Waiting for health check on port $PORT..."
for _ in $(seq 1 15); do
  if curl -fsS "http://localhost:${PORT}/healthz" >/dev/null 2>&1; then
    echo "==> $ENVIRONMENT is healthy."
    docker image prune -f >/dev/null 2>&1 || true
    exit 0
  fi
  sleep 2
done

echo "!! $ENVIRONMENT did not become healthy in time. Recent logs:" >&2
docker compose "${COMPOSE_FILES[@]}" logs --tail=100 >&2
exit 1
