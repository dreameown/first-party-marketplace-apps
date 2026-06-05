#!/usr/bin/env bash
set -euo pipefail

HERMES_PACKAGE_VERSION="20260605.1"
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
HERMES_DEFAULT_INFERENCE_PROVIDER="custom"
HERMES_DEFAULT_MODEL_ID="qwen3.6-flash"
HERMES_DEFAULT_OPENAI_API_KEY="nas-ai-system"
HERMES_PULL_ATTEMPT_TIMEOUT_SECONDS="1800"
HERMES_EDGE_PROXY_CONFIG_DIR="/var/lib/nas/edge-proxy.d"
HERMES_EDGE_PROXY_FRAGMENT="hermes-agent-runtime.json"
HERMES_API_KEY_FILE="api-server-key"
HERMES_NGINX_RUNTIME_CONF="nginx-runtime.conf"

hermes_log() { echo "[hermes-agent-runtime] $*"; }
hermes_warn() { echo "[hermes-agent-runtime][warn] $*" >&2; }
hermes_die() { echo "[hermes-agent-runtime][error] $*" >&2; exit 1; }

hermes_load_nas_env() {
  if [[ -f /etc/nas/nas.env ]]; then
    # shellcheck disable=SC1091
    source /etc/nas/nas.env
  fi
}

hermes_generate_secret() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 32
    return
  fi
  od -An -N32 -tx1 /dev/urandom | tr -d ' \n'
}

hermes_validate_api_key() {
  local value="$1"
  [[ -n "${value}" ]] || hermes_die "Hermes API key is required"
  case "${value}" in
    *[!A-Za-z0-9._-]*)
      hermes_die "Hermes API key may only contain A-Z, a-z, 0-9, dot, underscore, and dash"
      ;;
  esac
}

hermes_resolve_api_key() {
  local state_dir="$1"
  local configured_key="${HERMES_AGENT_API_KEY:-${NAS_HERMES_AGENT_API_KEY:-}}"
  if [[ -n "${configured_key}" ]]; then
    hermes_validate_api_key "${configured_key}"
    export HERMES_AGENT_API_KEY="${configured_key}"
    return
  fi

  local key_path="${state_dir}/${HERMES_API_KEY_FILE}"
  local existing_key=""
  if [[ -f "${key_path}" ]]; then
    existing_key="$(tr -d '[:space:]' <"${key_path}")"
  fi
  if [[ -z "${existing_key}" ]]; then
    existing_key="$(hermes_generate_secret)"
    mkdir -p "${state_dir}"
    local key_tmp
    key_tmp="$(mktemp)"
    printf '%s\n' "${existing_key}" >"${key_tmp}"
    install -m 0600 "${key_tmp}" "${key_path}"
    rm -f "${key_tmp}"
  fi
  hermes_validate_api_key "${existing_key}"
  export HERMES_AGENT_API_KEY="${existing_key}"
}

hermes_write_nginx_runtime_conf() {
  local state_dir="$1"
  local conf_path="${state_dir}/${HERMES_NGINX_RUNTIME_CONF}"
  mkdir -p "${state_dir}"
  local tmp
  tmp="$(mktemp)"
  cat >"${tmp}" <<NGINX
set \$hermes_api_key "${HERMES_AGENT_API_KEY}";
NGINX
  install -m 0640 -o root -g 101 "${tmp}" "${conf_path}"
  rm -f "${tmp}"
  export HERMES_NGINX_RUNTIME_CONF_HOST="${conf_path}"
}

hermes_yaml_string() {
  local value="$1"
  case "${value}" in
    *$'\n'*|*$'\r'*)
      hermes_die "YAML scalar contains a newline"
      ;;
  esac
  python3 - "$value" <<'PY'
import json
import sys

print(json.dumps(sys.argv[1], ensure_ascii=False))
PY
}

hermes_write_model_config() {
  mkdir -p "${HERMES_AGENT_DATA_HOST}"
  local config_path="${HERMES_AGENT_DATA_HOST}/config.yaml"
  local tmp
  tmp="$(mktemp)"
  cat >"${tmp}" <<YAML
model:
  default: $(hermes_yaml_string "${HERMES_MODEL_ID}")
  provider: $(hermes_yaml_string "${HERMES_INFERENCE_PROVIDER}")
  base_url: $(hermes_yaml_string "${HERMES_OPENAI_BASE_URL}")
  api_mode: chat_completions
providers: {}
fallback_providers: []
toolsets:
- hermes-cli
YAML
  install -m 0644 "${tmp}" "${config_path}"
  rm -f "${tmp}"
}

hermes_resolve_runtime_env() {
  hermes_load_nas_env
  local state_dir="${HERMES_STATE_DIR:-${HERMES_DEFAULT_STATE_DIR}}"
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
  hermes_resolve_api_key "${state_dir}"
  hermes_write_nginx_runtime_conf "${state_dir}"
  export HERMES_INFERENCE_PROVIDER="${HERMES_INFERENCE_PROVIDER:-${NAS_HERMES_INFERENCE_PROVIDER:-${HERMES_DEFAULT_INFERENCE_PROVIDER}}}"
  export HERMES_MODEL_ID="${HERMES_MODEL_ID:-${NAS_HERMES_MODEL_ID:-${HERMES_DEFAULT_MODEL_ID}}}"
  export HERMES_OPENAI_BASE_URL="${HERMES_OPENAI_BASE_URL:-${NAS_HERMES_UPSTREAM_OPENAI_BASE_URL:-http://nas-ai-gateway-proxy:8644/v1}}"
  export HERMES_OPENAI_API_BASE_URL="${HERMES_OPENAI_API_BASE_URL:-${HERMES_OPENAI_BASE_URL}}"
  export HERMES_OPENAI_API_KEY="${HERMES_OPENAI_API_KEY:-${NAS_HERMES_UPSTREAM_OPENAI_API_KEY:-${HERMES_DEFAULT_OPENAI_API_KEY}}}"
  export HERMES_AGENT_DATA_HOST="${HERMES_AGENT_DATA_HOST:-${workspace_root}/agent/hermes-runtime}"
  export HERMES_AGENT_WORKSPACE_HOST="${HERMES_AGENT_WORKSPACE_HOST:-${HERMES_AGENT_DATA_HOST}/workspace}"
  export NAS_RUN_HOST="${NAS_RUN_HOST:-${NAS_RUN_DIR:-/run/nas}}"
  hermes_write_model_config
}

hermes_edge_proxy_fragment_path() {
  printf '%s/%s\n' "${HERMES_EDGE_PROXY_CONFIG_DIR}" "${HERMES_EDGE_PROXY_FRAGMENT}"
}

hermes_write_edge_proxy_fragment() {
  local tmp
  mkdir -p "${HERMES_EDGE_PROXY_CONFIG_DIR}"
  tmp="$(mktemp)"
  cat >"${tmp}" <<JSON
{
  "service_upstreams": {
    "agent.hermes-runtime": {
      "host": "127.0.0.1",
      "port": ${HERMES_WEB_HOST_PORT}
    },
    "hermes-agent-runtime": {
      "host": "127.0.0.1",
      "port": ${HERMES_WEB_HOST_PORT}
    },
    "hermes-agent": {
      "host": "127.0.0.1",
      "port": ${HERMES_WEB_HOST_PORT}
    }
  }
}
JSON
  install -m 0644 "${tmp}" "$(hermes_edge_proxy_fragment_path)"
  rm -f "${tmp}"
}

hermes_remove_edge_proxy_fragment() {
  rm -f "$(hermes_edge_proxy_fragment_path)"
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

hermes_pull_with_timeout() {
  local image_ref="$1"
  if command -v timeout >/dev/null 2>&1; then
    timeout "${HERMES_PULL_ATTEMPT_TIMEOUT_SECONDS}" docker pull "${image_ref}"
    return
  fi
  docker pull "${image_ref}"
}

hermes_pull_agent_image() {
  local root="$1"
  local canonical_image="${HERMES_AGENT_IMAGE}"
  if docker image inspect "${canonical_image}" >/dev/null 2>&1; then
    hermes_log "image already present: ${canonical_image}"
    return
  fi

  if [[ "${canonical_image}" != "${HERMES_DEFAULT_IMAGE}" ]]; then
    hermes_log "pull image: ${canonical_image}"
    hermes_pull_with_timeout "${canonical_image}"
    return
  fi

  local candidate_file="${root}/images/hermes-agent-runtime-images.list"
  [[ -f "${candidate_file}" ]] || hermes_die "missing image candidate list: ${candidate_file}"

  local candidate
  local pulled_image=""
  while IFS= read -r candidate; do
    [[ -n "${candidate}" ]] || continue
    [[ "${candidate}" == \#* ]] && continue
    if docker image inspect "${candidate}" >/dev/null 2>&1; then
      hermes_log "image candidate already present: ${candidate}"
      pulled_image="${candidate}"
      break
    fi
    hermes_log "pull image candidate: ${candidate}"
    if hermes_pull_with_timeout "${candidate}"; then
      pulled_image="${candidate}"
      break
    fi
    hermes_warn "image candidate failed: ${candidate}"
  done <"${candidate_file}"

  [[ -n "${pulled_image}" ]] || hermes_die "all Hermes image candidates failed"
  if [[ "${pulled_image}" != "${canonical_image}" ]]; then
    docker tag "${pulled_image}" "${canonical_image}"
  fi
}
