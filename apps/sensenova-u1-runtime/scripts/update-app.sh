#!/usr/bin/env bash
set -euo pipefail

SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
SOURCE_ROOT="$(cd "${SELF_DIR}/.." && pwd)"
INSTALL_ROOT="/opt/nas-stack/apps/sensenova-u1-runtime"

usage() {
  cat <<USAGE
usage: $0 [options]

Options:
  --source-root <path>     installer package root (default: current package)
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

[[ -f "${SOURCE_ROOT}/docker-compose.yml" ]] || { echo "[sensenova-u1-app][error] missing docker-compose.yml under ${SOURCE_ROOT}" >&2; exit 1; }
[[ -x "${SOURCE_ROOT}/scripts/install-systemd.sh" ]] || { echo "[sensenova-u1-app][error] missing executable scripts/install-systemd.sh under ${SOURCE_ROOT}" >&2; exit 1; }

STATE_DIR="/var/lib/nas/app-installers/sensenova-u1-runtime"
mkdir -p "${STATE_DIR}" "$(dirname "${INSTALL_ROOT}")"

tmp_state="$(mktemp)"
write_state() {
  local status_code="$1"
  local reason_code="$2"
  local phase_code="$3"
  local progress_percent="$4"
  local detail_code="$5"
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
  "install_root": "${INSTALL_ROOT}"
}
JSON
  install -m 0644 "${tmp_state}" "${STATE_DIR}/install-state.json"
}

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

copy_runtime_files() {
  local staging_root="$1"
  rm -rf "${staging_root}"
  mkdir -p "${staging_root}"
  cp -R "${SOURCE_ROOT}/." "${staging_root}/"
  chmod +x "${staging_root}/scripts/start-runtime.sh" \
    "${staging_root}/scripts/stop-runtime.sh" \
    "${staging_root}/scripts/install-systemd.sh" \
    "${staging_root}/scripts/prepare-runtime-images.sh" \
    "${staging_root}/scripts/build-runtime-images.sh" \
    "${staging_root}/scripts/install-app.sh" \
    "${staging_root}/scripts/continue-install.sh" \
    "${staging_root}/scripts/update-app.sh" \
    "${staging_root}/scripts/uninstall-app.sh"
}

rollback_install_root() {
  local backup_root="$1"
  if [[ -d "${backup_root}" ]]; then
    rm -rf "${INSTALL_ROOT}"
    mv "${backup_root}" "${INSTALL_ROOT}"
    SENSENOVA_U1_INSTALL_ROOT="${INSTALL_ROOT}" "${INSTALL_ROOT}/scripts/install-systemd.sh" --no-start || true
  fi
}

preload_runtime_images() {
  (
    # shellcheck source=sensenova-runtime-common.sh
    source "${SOURCE_ROOT}/scripts/sensenova-runtime-common.sh"
    sensenova_prepare_compose_env
    sensenova_export_compose_env
    sensenova_docker_login_registry
    "${SOURCE_ROOT}/scripts/prepare-runtime-images.sh"
  )
}

restart_existing_runtime() {
  [[ -x "${INSTALL_ROOT}/scripts/install-systemd.sh" ]] || return 0
  SENSENOVA_U1_INSTALL_ROOT="${INSTALL_ROOT}" "${INSTALL_ROOT}/scripts/install-systemd.sh" --no-start || true
  systemctl reset-failed nas-sensenova-u1-runtime.service 2>/dev/null || true
  if [[ "${was_running}" -eq 1 ]]; then
    systemctl restart nas-sensenova-u1-runtime.service || true
  fi
}

trap 'rm -f "${tmp_state}"' EXIT

load_nas_env
was_running=0
if systemctl is-active --quiet nas-sensenova-u1-runtime.service; then
  was_running=1
fi
if docker ps --filter "name=^/nas-sensenova-u1-runtime$" --filter "status=running" --format '{{.Names}}' 2>/dev/null | grep -Fxq 'nas-sensenova-u1-runtime'; then
  was_running=1
fi

write_state 1 0 1 10 0
echo "[sensenova-u1-app] phase=1 prepare update"

write_state 1 0 2 25 0
echo "[sensenova-u1-app] phase=2 preload runtime images"
set +e
preload_runtime_images
rv=$?
set -e
if [[ "${rv}" -ne 0 ]]; then
  write_state 4 "${rv}" 9 100 "${rv}"
  systemctl reset-failed nas-sensenova-u1-runtime.service 2>/dev/null || true
  echo "[sensenova-u1-app][error] runtime image preload failed with exit ${rv}" >&2
  exit "${rv}"
fi

timestamp="$(date -u +"%Y%m%d%H%M%S")"
staging_root="${INSTALL_ROOT}.update.${timestamp}"
backup_root="${INSTALL_ROOT}.backup.${timestamp}"

write_state 1 0 3 40 0
echo "[sensenova-u1-app] phase=3 stage updated files"
copy_runtime_files "${staging_root}"

write_state 1 0 4 55 0
echo "[sensenova-u1-app] phase=4 swap install root"
if [[ -x "${INSTALL_ROOT}/scripts/stop-runtime.sh" ]]; then
  "${INSTALL_ROOT}/scripts/stop-runtime.sh" || true
fi
systemctl stop nas-sensenova-u1-runtime.service 2>/dev/null || true
if [[ -d "${INSTALL_ROOT}" ]]; then
  mv "${INSTALL_ROOT}" "${backup_root}"
fi
mv "${staging_root}" "${INSTALL_ROOT}"

set +e
SENSENOVA_U1_INSTALL_ROOT="${INSTALL_ROOT}" "${INSTALL_ROOT}/scripts/install-systemd.sh" --no-start
rv=$?
set -e
if [[ "${rv}" -ne 0 ]]; then
  rollback_install_root "${backup_root}"
  restart_existing_runtime
  write_state 4 "${rv}" 9 100 "${rv}"
  echo "[sensenova-u1-app][error] systemd update failed with exit ${rv}" >&2
  exit "${rv}"
fi

activate_skill || true

if [[ "${was_running}" -eq 1 ]]; then
  write_state 1 0 7 80 0
  echo "[sensenova-u1-app] phase=7 restart runtime"
  set +e
  systemctl restart nas-sensenova-u1-runtime.service
  rv=$?
  set -e
  if [[ "${rv}" -eq 20 ]]; then
    rollback_install_root "${backup_root}"
    restart_existing_runtime
    write_state 4 20 9 100 20
    echo "[sensenova-u1-app][error] updated runtime reported pending assets; rolled back to previous runtime" >&2
    exit 20
  fi
  if [[ "${rv}" -ne 0 ]]; then
    rollback_install_root "${backup_root}"
    restart_existing_runtime
    write_state 4 "${rv}" 9 100 "${rv}"
    echo "[sensenova-u1-app][error] runtime restart failed with exit ${rv}; rolled back to previous runtime" >&2
    exit "${rv}"
  fi
  rm -rf "${backup_root}"
  write_state 5 0 8 100 0
  echo "[sensenova-u1-app] updated and running"
  exit 0
fi

rm -rf "${backup_root}"
write_state 2 0 8 100 0
echo "[sensenova-u1-app] updated and staged"
