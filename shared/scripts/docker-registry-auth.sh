#!/usr/bin/env bash
# shellcheck shell=bash

nas_registry_auth_log() {
  echo "[nas-registry-auth] $*" >&2
}

nas_registry_auth_run_with_timeout() {
  local timeout_seconds="$1"
  shift
  if command -v timeout >/dev/null 2>&1; then
    timeout -k 2s "${timeout_seconds}" "$@"
    return
  fi

  "$@" &
  local child_pid="$!"
  (
    sleep "${timeout_seconds}"
    if kill -0 "${child_pid}" 2>/dev/null; then
      kill -TERM "${child_pid}" 2>/dev/null || true
      sleep 2
      kill -KILL "${child_pid}" 2>/dev/null || true
    fi
  ) &
  local watchdog_pid="$!"
  wait "${child_pid}"
  local child_status="$?"
  kill "${watchdog_pid}" 2>/dev/null || true
  wait "${watchdog_pid}" 2>/dev/null || true
  return "${child_status}"
}

nas_registry_auth_credentials() {
  local registry="$1"
  local env_prefix="$2"
  local username_var="${env_prefix}_REGISTRY_USERNAME"
  local password_var="${env_prefix}_REGISTRY_PASSWORD"
  local username="${!username_var:-}"
  local password="${!password_var:-}"

  if [[ -n "${password}" ]]; then
    if [[ -z "${username}" ]]; then
      username='robot$nas_pull'
    fi
    printf '%s\t%s\n' "${username}" "${password}"
    return 0
  fi

  local credentials_file="${NAS_DOCKER_REGISTRY_CREDENTIALS_FILE:-}"
  local candidates=()
  if [[ -n "${credentials_file}" ]]; then
    candidates+=("${credentials_file}")
  fi
  candidates+=(
    "${NAS_SECRETS_DIR:-/secret}/docker-registries.json"
    "${NAS_CONFIG_DIR:-/etc/nas}/docker-registries.json"
  )

  local file credentials
  for file in "${candidates[@]}"; do
    [[ -f "${file}" ]] || continue
    if credentials="$(python3 - "${file}" "${registry}" "${username}" <<'PY'
import json
import sys

path, registry, env_username = sys.argv[1:4]

with open(path, "r", encoding="utf-8") as handle:
    data = json.load(handle)

entry = None
if isinstance(data, dict):
    registries = data.get("registries")
    if isinstance(registries, list):
        for item in registries:
            if isinstance(item, dict) and item.get("host") == registry:
                entry = item
                break
    if entry is None:
        item = data.get(registry)
        if isinstance(item, dict):
            entry = item

if not isinstance(entry, dict):
    raise SystemExit(1)

password = str(entry.get("password") or "").strip()
if not password:
    raise SystemExit(1)
username = env_username or str(entry.get("username") or "").strip() or "robot$nas_pull"
print(f"{username}\t{password}")
PY
    )"; then
      printf '%s\n' "${credentials}"
      return 0
    fi
  done

  return 1
}

nas_docker_registry_login() {
  local registry="$1"
  local probe_image="$2"
  local env_prefix="$3"

  [[ -n "${registry}" && -n "${probe_image}" && -n "${env_prefix}" ]] || return 0

  if nas_registry_auth_run_with_timeout 8 docker manifest inspect "${probe_image}" >/dev/null 2>&1; then
    return 0
  fi

  local credentials
  if ! credentials="$(nas_registry_auth_credentials "${registry}" "${env_prefix}")"; then
    nas_registry_auth_log "credentials not configured for ${registry}; expected ${env_prefix}_REGISTRY_PASSWORD or NAS_DOCKER_REGISTRY_CREDENTIALS_FILE"
    return 1
  fi

  local username password
  username="${credentials%%$'\t'*}"
  password="${credentials#*$'\t'}"
  if [[ -z "${username}" || -z "${password}" ]]; then
    nas_registry_auth_log "credentials for ${registry} are incomplete"
    return 1
  fi

  if ! printf '%s\n' "${password}" | docker login "${registry}" -u "${username}" --password-stdin >/dev/null; then
    nas_registry_auth_log "docker login failed for ${registry}"
    return 1
  fi
}
