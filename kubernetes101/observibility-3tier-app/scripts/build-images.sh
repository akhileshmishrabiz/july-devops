#!/usr/bin/env bash
# Build backend/frontend images locally and side-load them into the kind nodes
# (no registry needed). Re-run after code changes, then:
#   kubectl -n 3-tier-app rollout restart deploy/backend deploy/frontend
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CLUSTER="obs-3tier"

docker build -t backend:local "$ROOT/app/backend"
docker build -t frontend:local "$ROOT/app/frontend"
kind load docker-image backend:local frontend:local --name "$CLUSTER"
