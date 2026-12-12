#!/usr/bin/env bash
# Removes everything the deploy created: containers, network, volume (data) and built images.
# Usage: ./scripts/destroy.sh
set -euo pipefail
cd "$(dirname "$0")/.."

docker compose down --volumes --rmi local --remove-orphans
echo "Environment removed."
