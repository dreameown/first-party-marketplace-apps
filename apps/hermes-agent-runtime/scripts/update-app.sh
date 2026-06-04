#!/usr/bin/env bash
set -euo pipefail

SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
SOURCE_ROOT="$(cd "${SELF_DIR}/.." && pwd)"
INSTALL_ROOT="/opt/nas-stack/apps/hermes-agent-runtime"
STATE_DIR="/var/lib/nas/app-installers/hermes-agent-runtime"

usage() {
  cat <<USAGE
usage: $0 [options]

Options:
  --source-root <path>     installer package root (default: current package)
  --install-root <path>    runtime install root (default: /opt/nas-stack/apps/hermes-agent-runtime)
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
      echo "[hermes-agent-runtime][error] unknown arg: $1" >&2
      usage
      exit 2
      ;;
  esac
done

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo "[hermes-agent-runtime][error] please run as root" >&2
  exit 1
fi

[[ -f "${SOURCE_ROOT}/docker-compose.yml" ]] || { echo "[hermes-agent-runtime][error] missing docker-compose.yml under ${SOURCE_ROOT}" >&2; exit 1; }
[[ -x "${SOURCE_ROOT}/scripts/install-systemd.sh" ]] || { echo "[hermes-agent-runtime][error] missing executable scripts/install-systemd.sh under ${SOURCE_ROOT}" >&2; exit 1; }

# shellcheck source=hermes-runtime-common.sh
source "${SOURCE_ROOT}/scripts/hermes-runtime-common.sh"

mkdir -p "${STATE_DIR}" "$(dirname "${INSTALL_ROOT}")"

copy_runtime_files() {
  local staging_root="$1"
  rm -rf "${staging_root}"
  mkdir -p "${staging_root}"
  cp -R "${SOURCE_ROOT}/." "${staging_root}/"
  chmod +x "${staging_root}/scripts/"*.sh
  if [[ -d "${staging_root}/ui" ]]; then
    find "${staging_root}/ui" -type d -exec chmod 0755 {} +
    find "${staging_root}/ui" -type f -exec chmod 0644 {} +
  fi
  printf '%s\n' "${HERMES_PACKAGE_VERSION}" >"${staging_root}/package-version"
}

rollback_install_root() {
  local backup_root="$1"
  if [[ -d "${backup_root}" ]]; then
    rm -rf "${INSTALL_ROOT}"
    mv "${backup_root}" "${INSTALL_ROOT}"
    HERMES_INSTALL_ROOT="${INSTALL_ROOT}" "${INSTALL_ROOT}/scripts/install-systemd.sh" --no-start || true
  fi
}

was_running=0
if systemctl is-active --quiet "${HERMES_SERVICE_NAME}.service"; then
  was_running=1
fi

hermes_write_state "${STATE_DIR}" 1 0 1 10 0 "${INSTALL_ROOT}"
hermes_log "prepare update"

if [[ -x "${INSTALL_ROOT}/scripts/stop-runtime.sh" ]]; then
  "${INSTALL_ROOT}/scripts/stop-runtime.sh" || true
fi
systemctl stop "${HERMES_SERVICE_NAME}.service" 2>/dev/null || true

timestamp="$(date -u +"%Y%m%d%H%M%S")"
staging_root="${INSTALL_ROOT}.update.${timestamp}"
backup_root="${INSTALL_ROOT}.backup.${timestamp}"

hermes_write_state "${STATE_DIR}" 1 0 2 35 0 "${INSTALL_ROOT}"
copy_runtime_files "${staging_root}"

hermes_write_state "${STATE_DIR}" 1 0 4 60 0 "${INSTALL_ROOT}"
if [[ -d "${INSTALL_ROOT}" ]]; then
  mv "${INSTALL_ROOT}" "${backup_root}"
fi
mv "${staging_root}" "${INSTALL_ROOT}"

set +e
HERMES_INSTALL_ROOT="${INSTALL_ROOT}" "${INSTALL_ROOT}/scripts/install-systemd.sh" --no-start
rv=$?
set -e
if [[ "${rv}" -ne 0 ]]; then
  rollback_install_root "${backup_root}"
  hermes_write_state "${STATE_DIR}" 4 "${rv}" 9 100 "${rv}" "${INSTALL_ROOT}"
  hermes_die "systemd update failed with exit ${rv}"
fi

rm -rf "${backup_root}"

if [[ "${was_running}" -eq 1 ]]; then
  hermes_write_state "${STATE_DIR}" 1 0 7 80 0 "${INSTALL_ROOT}"
  systemctl restart "${HERMES_SERVICE_NAME}.service"
  hermes_write_state "${STATE_DIR}" 5 0 8 100 0 "${INSTALL_ROOT}"
  hermes_log "updated and running"
  exit 0
fi

hermes_write_state "${STATE_DIR}" 2 0 8 100 0 "${INSTALL_ROOT}"
hermes_log "updated and staged"
