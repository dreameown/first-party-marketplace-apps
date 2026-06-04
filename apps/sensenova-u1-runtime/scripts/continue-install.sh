#!/usr/bin/env bash
set -euo pipefail

SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
SOURCE_ROOT="$(cd "${SELF_DIR}/.." && pwd)"
INSTALL_ROOT="/opt/nas-stack/apps/sensenova-u1-runtime"

usage() {
  cat <<USAGE
usage: $0 [options]

Options:
  --source-root <path>     installer package root; accepted for lifecycle compatibility
  --install-root <path>    runtime install root (default: /opt/nas-stack/apps/sensenova-u1-runtime)
  -h, --help               show this help
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --source-root)
      SOURCE_ROOT="$(cd "${2:-}" && pwd)"; shift 2 ;;
    --install-root)
      INSTALL_ROOT="${2:-}"; shift 2 ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "[sensenova-u1-app][error] unknown arg: $1" >&2
      usage
      exit 2
      ;;
  esac
done

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo "[sensenova-u1-app][error] please run as root" >&2
  exit 1
fi

[[ -x "${INSTALL_ROOT}/scripts/install-systemd.sh" ]] || { echo "[sensenova-u1-app][error] runtime install root is not staged: ${INSTALL_ROOT}" >&2; exit 1; }

STATE_DIR="/var/lib/nas/app-installers/sensenova-u1-runtime"
mkdir -p "${STATE_DIR}"

load_nas_env() {
  if [[ -f /etc/nas/nas.env ]]; then
    # shellcheck disable=SC1091
    source /etc/nas/nas.env
  fi
}

agent_home_dir() {
  local state_dir="${NAS_STATE_DIR:-/var/lib/nas}"
  printf '%s\n' "${NEXUSGEN_AGENT_HOME:-${state_dir}/agent-runtime}"
}

activate_skill() {
  local source_skill_dir="${INSTALL_ROOT}/skills/sensenova-u1-nas"
  local target_skill_dir
  target_skill_dir="$(agent_home_dir)/skills/media/sensenova-u1-nas"
  [[ -f "${source_skill_dir}/SKILL.md" ]] || return 0
  mkdir -p "$(dirname "${target_skill_dir}")"
  rm -rf "${target_skill_dir}"
  cp -R "${source_skill_dir}" "${target_skill_dir}"
  chmod -R u=rwX,go=rX "${target_skill_dir}"
}

try_activate_skill() {
  if activate_skill; then
    echo "[sensenova-u1-app] skill activated"
    return 0
  fi
  echo "[sensenova-u1-app][warn] skill activation failed; runtime remains installed" >&2
  return 0
}

tmp_state="$(mktemp)"
write_state() {
  local status_code="$1"
  local reason_code="$2"
  local phase_code="$3"
  local progress_percent="$4"
  local detail_code="$5"
  local model_request_path="${6:-}"
  local updated_at
  updated_at="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  cat >"${tmp_state}" <<JSON
{
  "schema_version": 1,
  "component_id": "ai.sensenova-u1",
  "install_status": ${status_code},
  "reason": ${reason_code},
  "phase": ${phase_code},
  "progress_percent": ${progress_percent},
  "detail_code": ${detail_code},
  "updated_at": "${updated_at}",
  "model_request_path": "${model_request_path}",
  "install_root": "${INSTALL_ROOT}"
}
JSON
  install -m 0644 "${tmp_state}" "${STATE_DIR}/install-state.json"
}

resolve_model_request_path() {
  (
    # shellcheck source=sensenova-runtime-common.sh
    source "${INSTALL_ROOT}/scripts/sensenova-runtime-common.sh"
    sensenova_apply_nas_config
    sensenova_apply_source_defaults
    sensenova_resolve_paths
    printf '%s/state/model-download-request.json\n' "${SENSENOVA_U1_WORKSPACE_HOST}"
  )
}

trap 'rm -f "${tmp_state}"' EXIT

load_nas_env
write_state 1 0 7 75 0
echo "[sensenova-u1-app] phase=7 check model assets and start runtime"

set +e
SENSENOVA_U1_INSTALL_ROOT="${INSTALL_ROOT}" "${INSTALL_ROOT}/scripts/install-systemd.sh"
rv=$?
set -e

if [[ "${rv}" -eq 20 ]]; then
  model_request_path="$(resolve_model_request_path 2>/dev/null || true)"
  write_state 3 20 6 70 20 "${model_request_path}"
  echo "[sensenova-u1-app] model/runtime assets are still pending"
  exit 0
fi
if [[ "${rv}" -ne 0 ]]; then
  write_state 4 "${rv}" 9 100 "${rv}"
  echo "[sensenova-u1-app][error] runtime start failed with exit ${rv}" >&2
  exit "${rv}"
fi

write_state 1 0 3 90 0
echo "[sensenova-u1-app] activate agent skill"
try_activate_skill

write_state 5 0 8 100 0
echo "[sensenova-u1-app] installed and started"
