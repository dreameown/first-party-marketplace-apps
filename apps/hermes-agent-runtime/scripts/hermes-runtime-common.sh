#!/usr/bin/env bash
set -euo pipefail

HERMES_PACKAGE_VERSION="20260618.4"
HERMES_APP_ID="agent.hermes-runtime"
HERMES_SERVICE_NAME="nas-hermes-agent-runtime"
HERMES_COMPOSE_PROJECT="nas-hermes-agent"
HERMES_DEFAULT_INSTALL_ROOT="/opt/nas-stack/apps/hermes-agent-runtime"
HERMES_DEFAULT_STATE_DIR="/var/lib/nas/app-installers/hermes-agent-runtime"
HERMES_RUNTIME_DATA_DIR_NAME="data"
HERMES_RUNTIME_WORKSPACE_DIR_NAME="workspace"
HERMES_DEFAULT_IMAGE="nousresearch/hermes-agent:latest"
HERMES_DEFAULT_HOST_PORT="38643"
HERMES_DEFAULT_WEB_HOST_PORT="38645"
HERMES_DEFAULT_UID="10000"
HERMES_DEFAULT_GID="10000"
HERMES_DEFAULT_INFERENCE_PROVIDER="custom"
HERMES_DEFAULT_MODEL_ID="qwen3.6-flash"
HERMES_DEFAULT_OPENAI_API_KEY="nas-ai-system"
HERMES_BUILTIN_DEFAULT_SEARCH_ENGINE_URL="https://www.baidu.com/s?wd="
HERMES_DEFAULT_GATEWAY_ALLOW_ALL_USERS="true"
HERMES_PULL_ATTEMPT_TIMEOUT_SECONDS="1800"
HERMES_EDGE_PROXY_CONFIG_DIR="/var/lib/nas/edge-proxy.d"
HERMES_EDGE_PROXY_FRAGMENT="hermes-agent-runtime.json"
HERMES_API_KEY_FILE="api-server-key"
HERMES_RUNTIME_ENV_FILE="runtime.env"
HERMES_NGINX_RUNTIME_CONF="nginx-runtime.conf"
HERMES_NAS_ENV_FILE="/etc/nas/nas.env"
HERMES_NAS_BACKEND_PM2_APP="nas-backend"
HERMES_RUNTIME_PERMISSION_MARKER=".nexusgen-hermes-permissions-v1"
HERMES_NETWORK_ACCESS_DIRECT=0
HERMES_NETWORK_ACCESS_PROXY=1
HERMES_NETWORK_ACCESS_GITHUB_MIRROR=2
HERMES_NETWORK_ACCESS_PROXY_AND_GITHUB_MIRROR=3
HERMES_DEFAULT_NETWORK_ACCESS_MODE="${HERMES_NETWORK_ACCESS_DIRECT}"
HERMES_DEFAULT_NO_PROXY="127.0.0.1,localhost,::1,nas-host-gateway,nas-ai-gateway-proxy,hermes-agent-runtime,hermes-api-adapter,hermes-web"
HERMES_GITHUB_MIRROR_PROFILE_OFF=0
HERMES_GITHUB_MIRROR_PROFILE_PUBLIC_PROXY=1
HERMES_DEFAULT_GITHUB_MIRROR_PROFILE="${HERMES_GITHUB_MIRROR_PROFILE_OFF}"
HERMES_PUBLIC_GITHUB_MIRROR_BASE_URL="https://gh-proxy.com/https://github.com/"
HERMES_MIRROR_PROFILE_OFF=0
HERMES_MIRROR_PROFILE_MAINLAND_PUBLIC=1
HERMES_DEFAULT_MIRROR_PROFILE="${HERMES_MIRROR_PROFILE_OFF}"
HERMES_MAINLAND_PIP_INDEX_URL="https://pypi.tuna.tsinghua.edu.cn/simple"
HERMES_MAINLAND_NPM_REGISTRY_URL="https://registry.npmmirror.com/"
HERMES_MAINLAND_GO_PROXY_URL="https://goproxy.cn,direct"
HERMES_MAINLAND_GO_SUMDB="sum.golang.google.cn"
HERMES_MAINLAND_CARGO_REGISTRY_URL="sparse+https://rsproxy.cn/index/"
HERMES_MAINLAND_CARGO_GIT_INDEX_URL="https://rsproxy.cn/crates.io-index"
HERMES_MAINLAND_HF_ENDPOINT_URL="https://hf-mirror.com"

hermes_log() { echo "[hermes-agent-runtime] $*"; }
hermes_warn() { echo "[hermes-agent-runtime][warn] $*" >&2; }
hermes_die() { echo "[hermes-agent-runtime][error] $*" >&2; exit 1; }

hermes_load_nas_env() {
  if [[ -f "${HERMES_NAS_ENV_FILE}" ]]; then
    # shellcheck disable=SC1091
    source "${HERMES_NAS_ENV_FILE}"
  fi
}

hermes_generate_secret() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 32
    return
  fi
  od -An -N32 -tx1 /dev/urandom | tr -d ' \n'
}

hermes_path_owner() {
  local path="$1"
  stat -c '%u:%g' "${path}" 2>/dev/null || true
}

hermes_directory_has_entries() {
  local path="$1"
  [[ -d "${path}" ]] || return 1
  find "${path}" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null | grep -q .
}

hermes_assert_runtime_data_path_healthy() {
  local path="$1"
  local label="$2"
  local parent
  parent="$(dirname "${path}")"

  if [[ ! -d "${parent}" ]]; then
    hermes_die "${label} parent is missing: ${parent}"
  fi
  if ! timeout 5s stat "${parent}" >/dev/null 2>&1; then
    hermes_die "${label} parent is not accessible: ${parent} (DATA_MOUNT_UNAVAILABLE)"
  fi

  mkdir -p "${path}" || hermes_die "${label} cannot be created: ${path} (DATA_MOUNT_UNAVAILABLE)"
  if ! timeout 5s stat "${path}" >/dev/null 2>&1; then
    hermes_die "${label} is not accessible: ${path} (DATA_MOUNT_UNAVAILABLE)"
  fi

  local probe="${path}/.hermes-data-healthcheck.$$"
  if ! (printf 'ok\n' >"${probe}" && sync -f "${probe}" >/dev/null 2>&1 && rm -f "${probe}") 2>/dev/null; then
    rm -f "${probe}" >/dev/null 2>&1 || true
    hermes_die "${label} is not writable: ${path} (DATA_MOUNT_UNAVAILABLE)"
  fi
}

hermes_ensure_runtime_permissions() {
  local uid="$1"
  local gid="$2"
  shift 2
  local expected_owner="${uid}:${gid}"
  local marker="${HERMES_AGENT_DATA_HOST}/${HERMES_RUNTIME_PERMISSION_MARKER}"
  local marker_value=""
  if [[ -f "${marker}" ]]; then
    marker_value="$(tr -d '[:space:]' <"${marker}")"
  fi

  local needs_recursive=0
  local path
  for path in "$@"; do
    mkdir -p "${path}"
    if [[ "$(hermes_path_owner "${path}")" != "${expected_owner}" ]]; then
      needs_recursive=1
    fi
  done

  if [[ "${needs_recursive}" -eq 0 && "${marker_value}" == "${expected_owner}" ]]; then
    return
  fi

  if [[ "${needs_recursive}" -eq 0 ]]; then
    printf '%s\n' "${expected_owner}" >"${marker}"
    chown "${expected_owner}" "${marker}"
    return
  fi

  local has_entries=0
  for path in "$@"; do
    if hermes_directory_has_entries "${path}"; then
      has_entries=1
      break
    fi
  done

  if [[ "${has_entries}" -eq 0 ]]; then
    chown "${expected_owner}" "$@"
  else
    hermes_log "initialize runtime workspace ownership; this runs only when the permission marker is missing or invalid"
    chown -R "${expected_owner}" "$@"
  fi
  printf '%s\n' "${expected_owner}" >"${marker}"
  chown "${expected_owner}" "${marker}"
}

hermes_read_env_file_value() {
  local env_file="$1"
  local key="$2"
  local line
  [[ -f "${env_file}" ]] || return 0
  while IFS= read -r line || [[ -n "${line}" ]]; do
    case "${line}" in
      "${key}="*)
        printf '%s\n' "${line#*=}"
        return 0
        ;;
    esac
  done <"${env_file}"
}

hermes_install_env_file() {
  local tmp="$1"
  local env_file="$2"
  local mode="0600"
  if [[ -f "${env_file}" ]]; then
    mode="$(stat -c '%a' "${env_file}" 2>/dev/null || printf '0600')"
  fi
  install -m "${mode}" "${tmp}" "${env_file}"
}

hermes_set_nas_env_key() {
  local key="$1"
  local value="$2"
  local env_file="${HERMES_NAS_ENV_FILE}"
  local env_dir
  env_dir="$(dirname "${env_file}")"
  mkdir -p "${env_dir}"

  local tmp
  tmp="$(mktemp)"
  local found=0
  local line
  if [[ -f "${env_file}" ]]; then
    while IFS= read -r line || [[ -n "${line}" ]]; do
      case "${line}" in
        "${key}="*)
          if [[ "${found}" -eq 0 ]]; then
            printf '%s=%s\n' "${key}" "${value}" >>"${tmp}"
            found=1
          fi
          ;;
        *)
          printf '%s\n' "${line}" >>"${tmp}"
          ;;
      esac
    done <"${env_file}"
  fi
  if [[ "${found}" -eq 0 ]]; then
    printf '%s=%s\n' "${key}" "${value}" >>"${tmp}"
  fi
  hermes_install_env_file "${tmp}" "${env_file}"
  rm -f "${tmp}"
}

hermes_ensure_nas_gateway_secret() {
  local file_secret
  file_secret="$(hermes_read_env_file_value "${HERMES_NAS_ENV_FILE}" GATEWAY_DEVICE_PROXY_SHARED_SECRET | tail -n 1)"
  local configured_secret="${GATEWAY_DEVICE_PROXY_SHARED_SECRET:-${NAS_GATEWAY_DEVICE_PROXY_SHARED_SECRET:-}}"
  local resolved_secret="${file_secret:-${configured_secret}}"

  if [[ -z "${resolved_secret}" ]]; then
    resolved_secret="$(hermes_generate_secret)"
    hermes_log "created NexusGen gateway secret"
  fi

  if [[ "${file_secret}" != "${resolved_secret}" ]]; then
    hermes_set_nas_env_key GATEWAY_DEVICE_PROXY_SHARED_SECRET "${resolved_secret}"
  fi

  export GATEWAY_DEVICE_PROXY_SHARED_SECRET="${resolved_secret}"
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

hermes_resolve_gateway_secret() {
  hermes_ensure_nas_gateway_secret
  [[ -n "${GATEWAY_DEVICE_PROXY_SHARED_SECRET:-}" ]] || hermes_die "NexusGen gateway secret is required"
}

hermes_resolve_gateway_runtime_env() {
  export GATEWAY_ALLOW_ALL_USERS="${GATEWAY_ALLOW_ALL_USERS:-${NAS_HERMES_GATEWAY_ALLOW_ALL_USERS:-${HERMES_DEFAULT_GATEWAY_ALLOW_ALL_USERS}}}"
  export HERMES_DEFAULT_SEARCH_ENGINE_URL="${HERMES_DEFAULT_SEARCH_ENGINE_URL:-${NAS_HERMES_DEFAULT_SEARCH_ENGINE_URL:-${HERMES_BUILTIN_DEFAULT_SEARCH_ENGINE_URL}}}"
  hermes_resolve_gateway_secret
}

hermes_schedule_nas_backend_gateway_env_refresh() {
  hermes_resolve_gateway_secret
  if ! command -v systemd-run >/dev/null 2>&1; then
    hermes_warn "systemd-run not found; nas-backend gateway env refresh will run on the next backend restart"
    return 0
  fi

  local unit_name="nas-hermes-refresh-nas-backend-env"
  local refresh_command
  refresh_command=$(
    cat <<CMD
for _ in \$(seq 1 24); do
  if command -v pm2 >/dev/null 2>&1 && pm2 describe "${HERMES_NAS_BACKEND_PM2_APP}" >/dev/null 2>&1; then
    set -a
    source "${HERMES_NAS_ENV_FILE}"
    set +a
    pm2 restart "${HERMES_NAS_BACKEND_PM2_APP}" --update-env
    pm2 save --force >/dev/null 2>&1 || true
    exit 0
  fi
  sleep 5
done
exit 0
CMD
  )

  systemd-run \
    --unit="${unit_name}" \
    --collect \
    --on-active=20s \
    /bin/bash -lc "${refresh_command}" >/dev/null 2>&1 \
    || hermes_warn "failed to schedule nas-backend gateway env refresh"
}

hermes_write_runtime_env_file() {
  local state_dir="$1"
  mkdir -p "${state_dir}"
  local env_path="${state_dir}/${HERMES_RUNTIME_ENV_FILE}"
  local tmp
  tmp="$(mktemp)"
  {
    printf 'GATEWAY_DEVICE_PROXY_SHARED_SECRET=%s\n' "${GATEWAY_DEVICE_PROXY_SHARED_SECRET}"
    printf 'GATEWAY_ALLOW_ALL_USERS=%s\n' "${GATEWAY_ALLOW_ALL_USERS}"
    printf 'HERMES_DEFAULT_SEARCH_ENGINE_URL=%s\n' "${HERMES_DEFAULT_SEARCH_ENGINE_URL}"
  } >"${tmp}"
  install -m 0600 "${tmp}" "${env_path}"
  rm -f "${tmp}"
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

hermes_validate_url_scalar() {
  local name="$1"
  local value="$2"
  case "${value}" in
    *$'\n'*|*$'\r'*)
      hermes_die "${name} contains a newline"
      ;;
    http://*|https://*)
      ;;
    *)
      hermes_die "${name} must start with http:// or https://"
      ;;
  esac
}

hermes_validate_plain_scalar() {
  local name="$1"
  local value="$2"
  case "${value}" in
    *$'\n'*|*$'\r'*)
      hermes_die "${name} contains a newline"
      ;;
  esac
}

hermes_network_mode_has() {
  local flag="$1"
  (( (HERMES_NETWORK_ACCESS_MODE & flag) == flag ))
}

hermes_validate_go_proxy() {
  local value="$1"
  local item
  IFS=',' read -ra items <<<"${value}"
  for item in "${items[@]}"; do
    item="${item#"${item%%[![:space:]]*}"}"
    item="${item%"${item##*[![:space:]]}"}"
    case "${item}" in
      direct|off|http://*|https://*)
        ;;
      *)
        hermes_die "HERMES_GO_PROXY_URL contains an invalid GOPROXY entry"
        ;;
    esac
  done
}

hermes_append_csv_unique() {
  local base="$1"
  local addition="$2"
  python3 - "$base" "$addition" <<'PY'
import sys

items = []
seen = set()
for chunk in sys.argv[1:]:
    for raw in chunk.split(","):
        item = raw.strip()
        if item and item not in seen:
            seen.add(item)
            items.append(item)
print(",".join(items))
PY
}

hermes_normalize_url_prefix() {
  local value="$1"
  value="${value%/}"
  printf '%s/\n' "${value}"
}

hermes_write_git_network_config() {
  local config_path="${HERMES_AGENT_DATA_HOST}/gitconfig"
  mkdir -p "${HERMES_AGENT_DATA_HOST}"
  rm -f "${config_path}"
  export HERMES_GIT_CONFIG_GLOBAL="/opt/data/gitconfig"
  if [[ -z "${HERMES_GITHUB_MIRROR_BASE_URL}" ]]; then
    return 0
  fi

  local mirror_prefix
  mirror_prefix="$(hermes_normalize_url_prefix "${HERMES_GITHUB_MIRROR_BASE_URL}")"
  local tmp
  tmp="$(mktemp)"
  cat >"${tmp}" <<GITCONFIG
[url "${mirror_prefix}"]
	insteadOf = https://github.com/
	insteadOf = git@github.com:
GITCONFIG
  install -m 0644 "${tmp}" "${config_path}"
  rm -f "${tmp}"
}

hermes_write_package_mirror_configs() {
  mkdir -p "${HERMES_AGENT_DATA_HOST}"
  export HERMES_PIP_CONFIG_FILE="/opt/data/pip.conf"
  export HERMES_NPM_CONFIG_USERCONFIG="/opt/data/npmrc"
  export HERMES_CARGO_HOME="/opt/data/cargo"

  local pip_config_path="${HERMES_AGENT_DATA_HOST}/pip.conf"
  rm -f "${pip_config_path}"
  if [[ -n "${HERMES_PIP_INDEX_URL}" ]]; then
    local pip_tmp
    pip_tmp="$(mktemp)"
    cat >"${pip_tmp}" <<PIPCONF
[global]
index-url = ${HERMES_PIP_INDEX_URL}
PIPCONF
    install -m 0644 "${pip_tmp}" "${pip_config_path}"
    rm -f "${pip_tmp}"
  fi

  local npm_config_path="${HERMES_AGENT_DATA_HOST}/npmrc"
  rm -f "${npm_config_path}"
  if [[ -n "${HERMES_NPM_REGISTRY_URL}" ]]; then
    local npm_tmp
    npm_tmp="$(mktemp)"
    cat >"${npm_tmp}" <<NPMRC
registry=${HERMES_NPM_REGISTRY_URL}
NPMRC
    install -m 0644 "${npm_tmp}" "${npm_config_path}"
    rm -f "${npm_tmp}"
  fi

  local cargo_config_dir="${HERMES_AGENT_DATA_HOST}/cargo"
  local cargo_config_path="${cargo_config_dir}/config.toml"
  rm -f "${cargo_config_path}"
  if [[ -n "${HERMES_CARGO_REGISTRY_URL}" || -n "${HERMES_CARGO_GIT_INDEX_URL}" ]]; then
    mkdir -p "${cargo_config_dir}"
    local cargo_tmp
    cargo_tmp="$(mktemp)"
    cat >"${cargo_tmp}" <<CARGOCONF
[source.crates-io]
replace-with = "hermes-mainland"

[source.hermes-mainland]
registry = "${HERMES_CARGO_REGISTRY_URL}"

[registries.hermes-mainland]
index = "${HERMES_CARGO_GIT_INDEX_URL}"
CARGOCONF
    install -m 0644 "${cargo_tmp}" "${cargo_config_path}"
    rm -f "${cargo_tmp}"
  fi
}

hermes_resolve_mirror_env() {
  HERMES_MIRROR_PROFILE="${HERMES_MIRROR_PROFILE:-${NAS_HERMES_MIRROR_PROFILE:-${HERMES_DEFAULT_MIRROR_PROFILE}}}"
  case "${HERMES_MIRROR_PROFILE}" in
    "${HERMES_MIRROR_PROFILE_OFF}"|"${HERMES_MIRROR_PROFILE_MAINLAND_PUBLIC}")
      ;;
    *)
      hermes_die "HERMES_MIRROR_PROFILE must be 0 or 1"
      ;;
  esac
  export HERMES_MIRROR_PROFILE

  local default_pip_index_url=""
  local default_npm_registry_url=""
  local default_go_proxy_url=""
  local default_go_sumdb=""
  local default_cargo_registry_url=""
  local default_cargo_git_index_url=""
  local default_hf_endpoint_url=""

  if [[ "${HERMES_MIRROR_PROFILE}" == "${HERMES_MIRROR_PROFILE_MAINLAND_PUBLIC}" ]]; then
    default_pip_index_url="${HERMES_MAINLAND_PIP_INDEX_URL}"
    default_npm_registry_url="${HERMES_MAINLAND_NPM_REGISTRY_URL}"
    default_go_proxy_url="${HERMES_MAINLAND_GO_PROXY_URL}"
    default_go_sumdb="${HERMES_MAINLAND_GO_SUMDB}"
    default_cargo_registry_url="${HERMES_MAINLAND_CARGO_REGISTRY_URL}"
    default_cargo_git_index_url="${HERMES_MAINLAND_CARGO_GIT_INDEX_URL}"
    default_hf_endpoint_url="${HERMES_MAINLAND_HF_ENDPOINT_URL}"
  fi

  HERMES_PIP_INDEX_URL="${HERMES_PIP_INDEX_URL:-${NAS_HERMES_PIP_INDEX_URL:-${default_pip_index_url}}}"
  HERMES_UV_INDEX_URL="${HERMES_UV_INDEX_URL:-${NAS_HERMES_UV_INDEX_URL:-${HERMES_PIP_INDEX_URL}}}"
  HERMES_NPM_REGISTRY_URL="${HERMES_NPM_REGISTRY_URL:-${NAS_HERMES_NPM_REGISTRY_URL:-${default_npm_registry_url}}}"
  HERMES_GO_PROXY_URL="${HERMES_GO_PROXY_URL:-${NAS_HERMES_GO_PROXY_URL:-${default_go_proxy_url}}}"
  HERMES_GO_SUMDB="${HERMES_GO_SUMDB:-${NAS_HERMES_GO_SUMDB:-${default_go_sumdb}}}"
  HERMES_CARGO_REGISTRY_URL="${HERMES_CARGO_REGISTRY_URL:-${NAS_HERMES_CARGO_REGISTRY_URL:-${default_cargo_registry_url}}}"
  HERMES_CARGO_GIT_INDEX_URL="${HERMES_CARGO_GIT_INDEX_URL:-${NAS_HERMES_CARGO_GIT_INDEX_URL:-${default_cargo_git_index_url}}}"
  HERMES_HF_ENDPOINT_URL="${HERMES_HF_ENDPOINT_URL:-${NAS_HERMES_HF_ENDPOINT_URL:-${default_hf_endpoint_url}}}"

  [[ -z "${HERMES_PIP_INDEX_URL}" ]] || hermes_validate_url_scalar "HERMES_PIP_INDEX_URL" "${HERMES_PIP_INDEX_URL}"
  [[ -z "${HERMES_UV_INDEX_URL}" ]] || hermes_validate_url_scalar "HERMES_UV_INDEX_URL" "${HERMES_UV_INDEX_URL}"
  [[ -z "${HERMES_NPM_REGISTRY_URL}" ]] || hermes_validate_url_scalar "HERMES_NPM_REGISTRY_URL" "${HERMES_NPM_REGISTRY_URL}"
  [[ -z "${HERMES_GO_PROXY_URL}" ]] || hermes_validate_go_proxy "${HERMES_GO_PROXY_URL}"
  [[ -z "${HERMES_GO_SUMDB}" ]] || hermes_validate_plain_scalar "HERMES_GO_SUMDB" "${HERMES_GO_SUMDB}"
  if [[ -n "${HERMES_CARGO_REGISTRY_URL}" && -z "${HERMES_CARGO_GIT_INDEX_URL}" ]]; then
    hermes_die "HERMES_CARGO_GIT_INDEX_URL is required when HERMES_CARGO_REGISTRY_URL is set"
  fi
  if [[ -z "${HERMES_CARGO_REGISTRY_URL}" && -n "${HERMES_CARGO_GIT_INDEX_URL}" ]]; then
    hermes_die "HERMES_CARGO_REGISTRY_URL is required when HERMES_CARGO_GIT_INDEX_URL is set"
  fi
  [[ -z "${HERMES_CARGO_REGISTRY_URL}" ]] || hermes_validate_url_scalar "HERMES_CARGO_REGISTRY_URL" "${HERMES_CARGO_REGISTRY_URL#sparse+}"
  [[ -z "${HERMES_CARGO_GIT_INDEX_URL}" ]] || hermes_validate_url_scalar "HERMES_CARGO_GIT_INDEX_URL" "${HERMES_CARGO_GIT_INDEX_URL}"
  [[ -z "${HERMES_HF_ENDPOINT_URL}" ]] || hermes_validate_url_scalar "HERMES_HF_ENDPOINT_URL" "${HERMES_HF_ENDPOINT_URL}"

  export HERMES_PIP_INDEX_URL
  export HERMES_UV_INDEX_URL
  export HERMES_NPM_REGISTRY_URL
  export HERMES_GO_PROXY_URL
  export HERMES_GO_SUMDB
  export HERMES_CARGO_REGISTRY_URL
  export HERMES_CARGO_GIT_INDEX_URL
  export HERMES_HF_ENDPOINT_URL
  hermes_write_package_mirror_configs
}

hermes_resolve_network_env() {
  HERMES_NETWORK_ACCESS_MODE="${HERMES_NETWORK_ACCESS_MODE:-${NAS_HERMES_NETWORK_ACCESS_MODE:-${HERMES_DEFAULT_NETWORK_ACCESS_MODE}}}"
  case "${HERMES_NETWORK_ACCESS_MODE}" in
    "${HERMES_NETWORK_ACCESS_DIRECT}"|"${HERMES_NETWORK_ACCESS_PROXY}"|"${HERMES_NETWORK_ACCESS_GITHUB_MIRROR}"|"${HERMES_NETWORK_ACCESS_PROXY_AND_GITHUB_MIRROR}")
      ;;
    *)
      hermes_die "HERMES_NETWORK_ACCESS_MODE must be 0, 1, 2, or 3"
      ;;
  esac
  export HERMES_NETWORK_ACCESS_MODE

  HERMES_OUTBOUND_PROXY_URL="${HERMES_OUTBOUND_PROXY_URL:-${NAS_HERMES_OUTBOUND_PROXY_URL:-}}"
  HERMES_GITHUB_MIRROR_PROFILE="${HERMES_GITHUB_MIRROR_PROFILE:-${NAS_HERMES_GITHUB_MIRROR_PROFILE:-${HERMES_DEFAULT_GITHUB_MIRROR_PROFILE}}}"
  case "${HERMES_GITHUB_MIRROR_PROFILE}" in
    "${HERMES_GITHUB_MIRROR_PROFILE_OFF}"|"${HERMES_GITHUB_MIRROR_PROFILE_PUBLIC_PROXY}")
      ;;
    *)
      hermes_die "HERMES_GITHUB_MIRROR_PROFILE must be 0 or 1"
      ;;
  esac
  export HERMES_GITHUB_MIRROR_PROFILE

  HERMES_GITHUB_MIRROR_BASE_URL="${HERMES_GITHUB_MIRROR_BASE_URL:-${NAS_HERMES_GITHUB_MIRROR_BASE_URL:-}}"
  if [[ -z "${HERMES_GITHUB_MIRROR_BASE_URL}" && "${HERMES_GITHUB_MIRROR_PROFILE}" == "${HERMES_GITHUB_MIRROR_PROFILE_PUBLIC_PROXY}" ]]; then
    HERMES_GITHUB_MIRROR_BASE_URL="${HERMES_PUBLIC_GITHUB_MIRROR_BASE_URL}"
  fi
  HERMES_NO_PROXY="${HERMES_NO_PROXY:-${NAS_HERMES_NO_PROXY:-${NO_PROXY:-${no_proxy:-}}}}"
  HERMES_NO_PROXY="$(hermes_append_csv_unique "${HERMES_NO_PROXY}" "${HERMES_DEFAULT_NO_PROXY}")"

  if hermes_network_mode_has "${HERMES_NETWORK_ACCESS_PROXY}"; then
    [[ -n "${HERMES_OUTBOUND_PROXY_URL}" ]] || hermes_die "HERMES_OUTBOUND_PROXY_URL is required when HERMES_NETWORK_ACCESS_MODE enables proxy access"
    hermes_validate_url_scalar "HERMES_OUTBOUND_PROXY_URL" "${HERMES_OUTBOUND_PROXY_URL}"
    export HERMES_HTTP_PROXY="${HERMES_OUTBOUND_PROXY_URL}"
    export HERMES_HTTPS_PROXY="${HERMES_OUTBOUND_PROXY_URL}"
    export HERMES_ALL_PROXY="${HERMES_OUTBOUND_PROXY_URL}"
  else
    export HERMES_HTTP_PROXY=""
    export HERMES_HTTPS_PROXY=""
    export HERMES_ALL_PROXY=""
  fi

  if hermes_network_mode_has "${HERMES_NETWORK_ACCESS_GITHUB_MIRROR}"; then
    [[ -n "${HERMES_GITHUB_MIRROR_BASE_URL}" ]] || hermes_die "HERMES_GITHUB_MIRROR_BASE_URL is required when HERMES_NETWORK_ACCESS_MODE enables GitHub mirror access"
    hermes_validate_url_scalar "HERMES_GITHUB_MIRROR_BASE_URL" "${HERMES_GITHUB_MIRROR_BASE_URL}"
  else
    HERMES_GITHUB_MIRROR_BASE_URL=""
  fi

  export HERMES_GITHUB_MIRROR_BASE_URL
  export HERMES_NO_PROXY
  hermes_write_git_network_config
  hermes_resolve_mirror_env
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
- safe
- skills
- todo
- clarify
- image_gen
plugins:
  enabled: []
YAML
  install -m 0644 "${tmp}" "${config_path}"
  rm -f "${tmp}"
}

hermes_sync_bundled_plugins() {
  local root="${ROOT:-}"
  [[ -n "${root}" ]] || return 0
  local source_plugins="${root}/plugins"
  local target_plugins="${HERMES_AGENT_DATA_HOST}/plugins"
  [[ -d "${source_plugins}" ]] || return 0
  mkdir -p "${target_plugins}"
  local plugin_name
  for plugin_name in "${source_plugins}"/*; do
    [[ -d "${plugin_name}" ]] || continue
    local name
    name="$(basename "${plugin_name}")"
    rm -rf "${target_plugins:?}/${name}"
    cp -R "${plugin_name}" "${target_plugins}/${name}"
  done
}

hermes_migrate_legacy_data_root() {
  local legacy_path="$1"
  local target_path="$2"

  [[ -d "${legacy_path}" ]] || return 0
  [[ "${legacy_path}" != "${target_path}" ]] || return 0
  hermes_directory_has_entries "${legacy_path}" || return 0
  if hermes_directory_has_entries "${target_path}"; then
    hermes_warn "legacy Hermes data root still exists at ${legacy_path}; target data root already has content at ${target_path}"
    return 0
  fi

  mkdir -p "$(dirname "${target_path}")"
  if [[ -d "${target_path}" ]]; then
    rmdir "${target_path}" 2>/dev/null || true
  fi
  mv "${legacy_path}" "${target_path}" \
    || hermes_die "failed to migrate legacy Hermes data root from ${legacy_path} to ${target_path}"
  hermes_log "migrated legacy Hermes data root to ${target_path}"
}

hermes_resolve_runtime_env() {
  hermes_load_nas_env
  local state_dir="${HERMES_STATE_DIR:-${HERMES_DEFAULT_STATE_DIR}}"
  local runtime_state_root="${NAS_STATE_DIR:-/var/lib/nas}/apps/hermes-agent-runtime"
  local host_mount_root="${NAS_WEED_MOUNT_HOST:-}"
  local workspace_root="${NAS_AI_WORKSPACE_ROOT_HOST:-}"
  if [[ -z "${workspace_root}" ]]; then
    [[ -n "${host_mount_root}" ]] || hermes_die "NAS_WEED_MOUNT_HOST is required when NAS_AI_WORKSPACE_ROOT_HOST is absent"
    [[ -n "${NAS_AI_WORKSPACE_REL:-}" ]] || hermes_die "NAS_AI_WORKSPACE_REL is required when NAS_AI_WORKSPACE_ROOT_HOST is absent"
    workspace_root="${host_mount_root}/${NAS_AI_WORKSPACE_REL}"
  fi
  local workspace_runtime_root="${workspace_root}/agent/hermes-runtime"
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
  hermes_resolve_gateway_runtime_env
  hermes_write_runtime_env_file "${state_dir}"
  local default_data_host="${runtime_state_root}/${HERMES_RUNTIME_DATA_DIR_NAME}"
  if [[ -z "${HERMES_AGENT_DATA_HOST:-}" ]]; then
    hermes_migrate_legacy_data_root "${workspace_runtime_root}/${HERMES_RUNTIME_DATA_DIR_NAME}" "${default_data_host}"
    hermes_migrate_legacy_data_root "${state_dir}/${HERMES_RUNTIME_DATA_DIR_NAME}" "${default_data_host}"
  fi
  export HERMES_AGENT_DATA_HOST="${HERMES_AGENT_DATA_HOST:-${default_data_host}}"
  export HERMES_AGENT_WORKSPACE_HOST="${HERMES_AGENT_WORKSPACE_HOST:-${workspace_runtime_root}/${HERMES_RUNTIME_WORKSPACE_DIR_NAME}}"
  export NAS_RUN_HOST="${NAS_RUN_HOST:-${NAS_RUN_DIR:-/run/nas}}"
  hermes_assert_runtime_data_path_healthy "${HERMES_AGENT_DATA_HOST}" "Hermes data root"
  hermes_assert_runtime_data_path_healthy "${HERMES_AGENT_WORKSPACE_HOST}" "Hermes workspace root"
  hermes_resolve_network_env
  hermes_write_model_config
  hermes_sync_bundled_plugins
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
  local state_dir="${HERMES_STATE_DIR:-${HERMES_DEFAULT_STATE_DIR}}"
  local env_path="${state_dir}/${HERMES_RUNTIME_ENV_FILE}"
  if docker compose version >/dev/null 2>&1; then
    if [[ -f "${env_path}" ]]; then
      docker compose --env-file "${env_path}" -p "${HERMES_COMPOSE_PROJECT}" -f "${root}/docker-compose.yml" "$@"
    else
      docker compose -p "${HERMES_COMPOSE_PROJECT}" -f "${root}/docker-compose.yml" "$@"
    fi
    return
  fi
  if command -v docker-compose >/dev/null 2>&1; then
    if [[ -f "${env_path}" ]]; then
      docker-compose --env-file "${env_path}" -p "${HERMES_COMPOSE_PROJECT}" -f "${root}/docker-compose.yml" "$@"
    else
      docker-compose -p "${HERMES_COMPOSE_PROJECT}" -f "${root}/docker-compose.yml" "$@"
    fi
    return
  fi
  hermes_die "docker compose is required"
}

hermes_container_env_value() {
  local container_name="$1"
  local env_name="$2"
  docker inspect "${container_name}" --format '{{range .Config.Env}}{{println .}}{{end}}' 2>/dev/null \
    | while IFS= read -r line; do
        case "${line}" in
          "${env_name}="*)
            printf '%s\n' "${line#*=}"
            return 0
            ;;
        esac
      done
}

hermes_recreate_service_if_env_drift() {
  local root="$1"
  local service_name="$2"
  local container_name="$3"
  shift 3

  docker inspect "${container_name}" >/dev/null 2>&1 || return 0

  local pair
  local env_name
  local desired_value
  local actual_value
  local mismatch_count=0
  for pair in "$@"; do
    env_name="${pair%%=*}"
    desired_value="${pair#*=}"
    actual_value="$(hermes_container_env_value "${container_name}" "${env_name}")"
    if [[ "${actual_value}" != "${desired_value}" ]]; then
      mismatch_count=$((mismatch_count + 1))
    fi
  done

  if [[ "${mismatch_count}" -eq 0 ]]; then
    return 0
  fi

  hermes_log "recreate ${service_name} because runtime environment changed"
  hermes_compose "${root}" up -d --force-recreate --no-deps "${service_name}"
}

hermes_reconcile_runtime_container_env() {
  local root="$1"
  hermes_recreate_service_if_env_drift \
    "${root}" \
    hermes-agent-runtime \
    nas-hermes-agent-runtime \
    "API_SERVER_KEY=${HERMES_AGENT_API_KEY}" \
    "GATEWAY_ALLOW_ALL_USERS=${GATEWAY_ALLOW_ALL_USERS}" \
    "HERMES_DEFAULT_SEARCH_ENGINE_URL=${HERMES_DEFAULT_SEARCH_ENGINE_URL}" \
    "OPENAI_BASE_URL=${HERMES_OPENAI_BASE_URL}" \
    "OPENAI_API_KEY=${HERMES_OPENAI_API_KEY}"

  hermes_recreate_service_if_env_drift \
    "${root}" \
    hermes-api-adapter \
    nas-hermes-api-adapter \
    "API_SERVER_KEY=${HERMES_AGENT_API_KEY}" \
    "GATEWAY_ALLOW_ALL_USERS=${GATEWAY_ALLOW_ALL_USERS}" \
    "GATEWAY_DEVICE_PROXY_SHARED_SECRET=${GATEWAY_DEVICE_PROXY_SHARED_SECRET}" \
    "HERMES_DEFAULT_SEARCH_ENGINE_URL=${HERMES_DEFAULT_SEARCH_ENGINE_URL}" \
    "OPENAI_BASE_URL=${HERMES_OPENAI_BASE_URL}" \
    "OPENAI_API_KEY=${HERMES_OPENAI_API_KEY}" \
    "NAS_SYSTEM_API_BASE_URL=${NAS_SYSTEM_API_BASE_URL:-http://nas-host-gateway:3000}"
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
