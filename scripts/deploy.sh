#!/usr/bin/env bash
# Provision the whole architecture from scratch on any Linux machine.
# Usage: ./scripts/deploy.sh
set -euo pipefail

# Always run from the repository root, no matter where the script is called from
cd "$(dirname "$0")/.."

log() { echo -e "\n\033[1;34m==> $*\033[0m"; }

# Host port for the load balancer (override with: APP_PORT=9090 ./scripts/deploy.sh)
export APP_PORT="${APP_PORT:-8088}"
export APP_URL="http://localhost:${APP_PORT}"

# ---------- 1. Prerequisites ----------
log "Checking prerequisites"

if ! command -v docker >/dev/null 2>&1; then
  echo "Docker not found. Installing with the official script (needs sudo)..."
  curl -fsSL https://get.docker.com | sudo sh
  sudo usermod -aG docker "$USER" || true
  echo "Docker installed. If you get 'permission denied', log out and in again (or run: newgrp docker)."
fi

if ! docker compose version >/dev/null 2>&1; then
  echo "ERROR: the Docker Compose plugin is missing."
  echo "Install it with: sudo apt-get install -y docker-compose-v2   (Ubuntu/Debian)"
  echo "            or: sudo apt-get install -y docker-compose-plugin (Docker's own repo)"
  exit 1
fi

docker --version
docker compose version

# ---------- 2. Build and start ----------
log "Building images and starting containers"
docker compose up -d --build

# ---------- 3. Wait until the app is healthy ----------
log "Waiting for the app to become healthy"
for i in $(seq 1 30); do
  if curl -sf "$APP_URL/health" >/dev/null; then
    echo "App is up."
    break
  fi
  if [ "$i" -eq 30 ]; then
    echo "ERROR: app did not become healthy in time. Logs:"
    docker compose logs --tail=50
    exit 1
  fi
  sleep 2
done

docker compose ps

# ---------- 4. Run the tests ----------
log "Running tests"
./scripts/test.sh

log "Done! Open $APP_URL"
