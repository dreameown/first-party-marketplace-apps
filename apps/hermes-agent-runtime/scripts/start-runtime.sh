#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=hermes-runtime-common.sh
source "${ROOT}/scripts/hermes-runtime-common.sh"

hermes_resolve_runtime_env
STATE_DIR="${HERMES_STATE_DIR:-${HERMES_DEFAULT_STATE_DIR}}"
mkdir -p "${HERMES_AGENT_DATA_HOST}" "${HERMES_AGENT_WORKSPACE_HOST}"
hermes_ensure_runtime_permissions \
  "${HERMES_AGENT_UID}" \
  "${HERMES_AGENT_GID}" \
  "${HERMES_AGENT_DATA_HOST}" \
  "${HERMES_AGENT_WORKSPACE_HOST}"
hermes_write_edge_proxy_fragment

hermes_log "start runtime stack on 127.0.0.1:${HERMES_WEB_HOST_PORT}"
hermes_compose "${ROOT}" up -d hermes-agent-runtime hermes-api-adapter hermes-web
hermes_reconcile_runtime_container_env "${ROOT}"
hermes_write_state "${STATE_DIR}" 5 0 8 100 0 "${ROOT}"
