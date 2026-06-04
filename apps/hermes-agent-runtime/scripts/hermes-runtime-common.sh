#!/usr/bin/env bash
set -euo pipefail

HERMES_PACKAGE_VERSION="20260604.10"
HERMES_APP_ID="agent.hermes-runtime"
HERMES_SERVICE_NAME="nas-hermes-agent-runtime"
HERMES_COMPOSE_PROJECT="nas-hermes-agent"
HERMES_DEFAULT_INSTALL_ROOT="/opt/nas-stack/apps/hermes-agent-runtime"
HERMES_DEFAULT_STATE_DIR="/var/lib/nas/app-installers/hermes-agent-runtime"
HERMES_DEFAULT_IMAGE="nousresearch/hermes-agent:latest"
HERMES_DEFAULT_HOST_PORT="38643"
HERMES_DEFAULT_WEB_HOST_PORT="38645"
HERMES_DEFAULT_UID="10000"
HERMES_DEFAULT_GID="10000"

hermes_log() { echo "[hermes-agent-runtime] $*"; }
hermes_warn() { echo "[hermes-agent-runtime][warn] $*" >&2; }
hermes_die() { echo "[hermes-agent-runtime][error] $*" >&2; exit 1; }

hermes_load_nas_env() {
  if [[ -f /etc/nas/nas.env ]]; then
    # shellcheck disable=SC1091
    source /etc/nas/nas.env
  fi
}

hermes_resolve_runtime_env() {
  hermes_load_nas_env
  local host_mount_root="${NAS_WEED_MOUNT_HOST:-}"
  local workspace_root="${NAS_AI_WORKSPACE_ROOT_HOST:-}"
  if [[ -z "${workspace_root}" ]]; then
    [[ -n "${host_mount_root}" ]] || hermes_die "NAS_WEED_MOUNT_HOST is required when NAS_AI_WORKSPACE_ROOT_HOST is absent"
    [[ -n "${NAS_AI_WORKSPACE_REL:-}" ]] || hermes_die "NAS_AI_WORKSPACE_REL is required when NAS_AI_WORKSPACE_ROOT_HOST is absent"
    workspace_root="${host_mount_root}/${NAS_AI_WORKSPACE_REL}"
  fi
  export HERMES_AGENT_IMAGE="${HERMES_AGENT_IMAGE:-${NAS_HERMES_AGENT_IMAGE:-${HERMES_DEFAULT_IMAGE}}}"
  export HERMES_AGENT_HOST_PORT="${HERMES_AGENT_HOST_PORT:-${NAS_HERMES_AGENT_HOST_PORT:-${HERMES_DEFAULT_HOST_PORT}}}"
  export HERMES_WEB_HOST_PORT="${HERMES_WEB_HOST_PORT:-${NAS_HERMES_WEB_HOST_PORT:-${HERMES_DEFAULT_WEB_HOST_PORT}}}"
  export HERMES_AGENT_UID="${HERMES_AGENT_UID:-${NAS_HERMES_AGENT_UID:-${HERMES_DEFAULT_UID}}}"
  export HERMES_AGENT_GID="${HERMES_AGENT_GID:-${NAS_HERMES_AGENT_GID:-${HERMES_DEFAULT_GID}}}"
  export HERMES_AGENT_API_KEY="${HERMES_AGENT_API_KEY:-${NAS_HERMES_AGENT_API_KEY:-}}"
  export HERMES_OPENAI_API_BASE_URL="${HERMES_OPENAI_API_BASE_URL:-${NAS_HERMES_UPSTREAM_OPENAI_API_BASE_URL:-http://nas-ai-gateway-proxy:8644/v1}}"
  export HERMES_OPENAI_API_KEY="${HERMES_OPENAI_API_KEY:-${NAS_HERMES_UPSTREAM_OPENAI_API_KEY:-}}"
  export HERMES_AGENT_DATA_HOST="${HERMES_AGENT_DATA_HOST:-${workspace_root}/agent/hermes-runtime}"
  export HERMES_AGENT_WORKSPACE_HOST="${HERMES_AGENT_WORKSPACE_HOST:-${HERMES_AGENT_DATA_HOST}/workspace}"
  export NAS_RUN_HOST="${NAS_RUN_HOST:-${NAS_RUN_DIR:-/run/nas}}"
}

hermes_write_state() {
  local state_dir="$1"
  local status_code="$2"
  local reason_code="$3"
  local phase_code="$4"
  local progress_percent="$5"
  local detail_code="$6"
  local install_root="$7"
  local updated_at
  updated_at="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  mkdir -p "${state_dir}"
  local tmp
  tmp="$(mktemp)"
  cat >"${tmp}" <<JSON
{
  "schema_version": 1,
  "component_id": "${HERMES_APP_ID}",
  "package_version": "${HERMES_PACKAGE_VERSION}",
  "install_status": ${status_code},
  "reason": ${reason_code},
  "phase": ${phase_code},
  "progress_percent": ${progress_percent},
  "detail_code": ${detail_code},
  "updated_at": "${updated_at}",
  "install_root": "${install_root}"
}
JSON
  install -m 0644 "${tmp}" "${state_dir}/install-state.json"
  rm -f "${tmp}"
}

hermes_installed_version() {
  local marker="$1/package-version"
  [[ -f "${marker}" ]] || return 1
  tr -d '[:space:]' <"${marker}"
}

hermes_compose() {
  local root="$1"
  shift
  if docker compose version >/dev/null 2>&1; then
    docker compose -p "${HERMES_COMPOSE_PROJECT}" -f "${root}/docker-compose.yml" "$@"
    return
  fi
  if command -v docker-compose >/dev/null 2>&1; then
    docker-compose -p "${HERMES_COMPOSE_PROJECT}" -f "${root}/docker-compose.yml" "$@"
    return
  fi
  hermes_die "docker compose is required"
}
