#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# shellcheck source=sensenova-runtime-common.sh
source "${ROOT}/scripts/sensenova-runtime-common.sh"

if ! sensenova_try_prepare_compose_env; then
  sensenova_warn "nas-config is unavailable while stopping; using compose-only placeholders"
  sensenova_export_compose_stop_fallback_env
fi

if docker compose -p nas-sensenova-u1 -f "${ROOT}/docker-compose.yml" down --remove-orphans --volumes; then
  sensenova_log "runtime stopped"
  exit 0
fi

sensenova_warn "docker compose down failed; removing runtime container directly"
docker rm -f nas-sensenova-u1-runtime >/dev/null 2>&1 || true
sensenova_log "runtime stopped"
