#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
docker compose -p nas-sensenova-u1 -f "${ROOT}/docker-compose.yml" down --remove-orphans --volumes
