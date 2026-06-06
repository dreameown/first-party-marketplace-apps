#!/usr/bin/env bash
set -euo pipefail

SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
SOURCE_ROOT="$(cd "${SELF_DIR}/.." && pwd)"
INSTALL_ROOT="/opt/nas-stack/apps/hermes-agent-runtime"
STATE_DIR="/var/lib/nas/app-installers/hermes-agent-runtime"
START_AFTER_INSTALL=1
METADATA_ONLY=0

usage() {
  cat <<USAGE
usage: $0 [options]

Options:
  --source-root <path>     installer package root (default: current package)
  --install-root <path>    runtime install root (default: /opt/nas-stack/apps/hermes-agent-runtime)
  --no-start               stage files only; do not install/start the runtime service
  --metadata-only          sync app metadata and bundled skills without touching runtime containers
  -h, --help               show this help
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --source-root)
      SOURCE_ROOT="$(cd "${2:-}" && pwd)"; shift 2 ;;
    --install-root)
      INSTALL_ROOT="${2:-}"; shift 2 ;;
    --no-start)
      START_AFTER_INSTALL=0; shift ;;
    --metadata-only)
      METADATA_ONLY=1; START_AFTER_INSTALL=0; shift ;;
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

mkdir -p "${STATE_DIR}"
existing_version="$(hermes_installed_version "${INSTALL_ROOT}" 2>/dev/null || true)"

sync_package_item() {
  local source_item="$1"
  local target_item="$2"
  if [[ -d "${source_item}" ]]; then
    mkdir -p "${target_item}"
    (
      shopt -s dotglob nullglob
      rm -rf "${target_item:?}/"*
      cp -R "${source_item}/." "${target_item}/"
    )
    return
  fi
  rm -f "${target_item}"
  cp "${source_item}" "${target_item}"
}

if [[ "${METADATA_ONLY}" -eq 1 ]]; then
  hermes_log "sync metadata to ${INSTALL_ROOT}"
  mkdir -p "${INSTALL_ROOT}"
  metadata_items=(
    README.md
    docker-compose.yml
    manifests
    images
    proxy.Dockerfile
    plugins
    scripts
    skills
    ui
  )
  for item in "${metadata_items[@]}"; do
    if [[ -e "${SOURCE_ROOT}/${item}" ]]; then
      sync_package_item "${SOURCE_ROOT}/${item}" "${INSTALL_ROOT}/${item}"
    fi
  done
  chmod +x "${INSTALL_ROOT}/scripts/"*.sh
  find "${INSTALL_ROOT}/ui" -type d -exec chmod 0755 {} +
  find "${INSTALL_ROOT}/ui" -type f -exec chmod 0644 {} +
  printf '%s\n' "${HERMES_PACKAGE_VERSION}" >"${INSTALL_ROOT}/package-version"
  hermes_write_state "${STATE_DIR}" 3 0 6 70 0 "${INSTALL_ROOT}"
  hermes_log "metadata synced"
  exit 0
fi

if [[ "${existing_version}" == "${HERMES_PACKAGE_VERSION}" && -f "${INSTALL_ROOT}/docker-compose.yml" ]]; then
  hermes_log "same version already installed: ${HERMES_PACKAGE_VERSION}"
  if [[ "${START_AFTER_INSTALL}" -eq 1 ]]; then
    HERMES_INSTALL_ROOT="${INSTALL_ROOT}" "${INSTALL_ROOT}/scripts/install-systemd.sh" --no-start
    systemctl restart "${HERMES_SERVICE_NAME}.service"
    hermes_write_state "${STATE_DIR}" 5 0 8 100 0 "${INSTALL_ROOT}"
  else
    hermes_write_state "${STATE_DIR}" 2 0 8 100 0 "${INSTALL_ROOT}"
  fi
  exit 0
fi

hermes_write_state "${STATE_DIR}" 1 0 1 10 0 "${INSTALL_ROOT}"
hermes_log "copy files to ${INSTALL_ROOT}"
if [[ -x "${INSTALL_ROOT}/scripts/stop-runtime.sh" ]]; then
  "${INSTALL_ROOT}/scripts/stop-runtime.sh" || true
fi
rm -rf "${INSTALL_ROOT}"
mkdir -p "${INSTALL_ROOT}"
cp -R "${SOURCE_ROOT}/." "${INSTALL_ROOT}/"
chmod +x "${INSTALL_ROOT}/scripts/"*.sh
printf '%s\n' "${HERMES_PACKAGE_VERSION}" >"${INSTALL_ROOT}/package-version"

if [[ "${START_AFTER_INSTALL}" -eq 0 ]]; then
  hermes_write_state "${STATE_DIR}" 2 0 8 100 0 "${INSTALL_ROOT}"
  hermes_log "staged at ${INSTALL_ROOT}"
  exit 0
fi

hermes_write_state "${STATE_DIR}" 1 0 4 60 0 "${INSTALL_ROOT}"
HERMES_INSTALL_ROOT="${INSTALL_ROOT}" "${INSTALL_ROOT}/scripts/install-systemd.sh" --no-start
systemctl restart "${HERMES_SERVICE_NAME}.service"
hermes_write_state "${STATE_DIR}" 5 0 8 100 0 "${INSTALL_ROOT}"
hermes_log "installed and running"
