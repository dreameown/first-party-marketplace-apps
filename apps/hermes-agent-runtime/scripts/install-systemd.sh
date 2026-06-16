#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=hermes-runtime-common.sh
source "${ROOT}/scripts/hermes-runtime-common.sh"

SYSTEMD_DIR="${SYSTEMD_DIR:-/etc/systemd/system}"
INSTALL_ROOT="${HERMES_INSTALL_ROOT:-${ROOT}}"
START_RUNTIME=1

if [[ "${1:-}" == "uninstall" ]]; then
  systemctl disable --now "${HERMES_SERVICE_NAME}.service" 2>/dev/null || true
  rm -f "${SYSTEMD_DIR}/${HERMES_SERVICE_NAME}.service"
  systemctl daemon-reload
  hermes_log "systemd service removed"
  exit 0
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-start)
      START_RUNTIME=0
      shift
      ;;
    *)
      hermes_die "unknown arg: $1"
      ;;
  esac
done

tmp="$(mktemp)"
trap 'rm -f "${tmp}"' EXIT
hermes_load_nas_env
STATE_DIR="${HERMES_STATE_DIR:-${HERMES_DEFAULT_STATE_DIR}}"
hermes_resolve_gateway_runtime_env
hermes_write_runtime_env_file "${STATE_DIR}"
hermes_schedule_nas_backend_gateway_env_refresh
sed -e "s|/opt/nas-stack/apps/hermes-agent-runtime|${INSTALL_ROOT}|g" \
  "${ROOT}/deploy/systemd/${HERMES_SERVICE_NAME}.service" >"${tmp}"
install -m 0644 "${tmp}" "${SYSTEMD_DIR}/${HERMES_SERVICE_NAME}.service"
systemctl daemon-reload
systemctl enable "${HERMES_SERVICE_NAME}.service"
if [[ "${START_RUNTIME}" -eq 0 ]]; then
  hermes_log "systemd service installed without runtime start"
  exit 0
fi
systemctl restart "${HERMES_SERVICE_NAME}.service"
systemctl status "${HERMES_SERVICE_NAME}.service" --no-pager || true
hermes_log "systemd service installed"
