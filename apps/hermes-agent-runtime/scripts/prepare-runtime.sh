#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=hermes-runtime-common.sh
source "${ROOT}/scripts/hermes-runtime-common.sh"

hermes_resolve_runtime_env
STATE_DIR="${HERMES_STATE_DIR:-${HERMES_DEFAULT_STATE_DIR}}"
LOCK_DIR="${STATE_DIR}/prepare-runtime.lock"

if ! mkdir "${LOCK_DIR}" 2>/dev/null; then
  lock_pid="$(cat "${LOCK_DIR}/pid" 2>/dev/null || true)"
  if [[ -n "${lock_pid}" ]] && ! kill -0 "${lock_pid}" 2>/dev/null; then
    rm -rf "${LOCK_DIR}"
    mkdir "${LOCK_DIR}"
  else
    hermes_log "runtime preparation lock is held"
    exit 0
  fi
fi
printf '%s\n' "$$" >"${LOCK_DIR}/pid"
if [[ ! -d "${LOCK_DIR}" ]]; then
  hermes_log "runtime preparation lock is held"
  exit 0
fi
trap 'rm -rf "${LOCK_DIR}"' EXIT

hermes_write_state "${STATE_DIR}" 3 0 6 70 0 "${ROOT}"

if docker image inspect "${HERMES_AGENT_IMAGE}" >/dev/null 2>&1; then
  hermes_log "image already present: ${HERMES_AGENT_IMAGE}"
else
  hermes_log "pull image: ${HERMES_AGENT_IMAGE}"
  docker pull "${HERMES_AGENT_IMAGE}"
fi

if docker image inspect "nas/hermes-runtime-socket-proxy:20260604" >/dev/null 2>&1; then
  hermes_log "socket proxy image already present"
else
  hermes_log "build socket proxy image"
  hermes_compose "${ROOT}" build nas-ai-gateway-proxy
fi

hermes_log "start compose project ${HERMES_COMPOSE_PROJECT}"
hermes_compose "${ROOT}" up -d hermes-agent-runtime
hermes_write_state "${STATE_DIR}" 5 0 8 100 0 "${ROOT}"
