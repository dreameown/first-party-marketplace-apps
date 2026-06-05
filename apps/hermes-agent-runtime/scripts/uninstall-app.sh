#!/usr/bin/env bash
set -euo pipefail

INSTALL_ROOT="/opt/nas-stack/apps/hermes-agent-runtime"
REMOVE_APP_ROOT=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install-root)
      INSTALL_ROOT="${2:-}"; shift 2 ;;
    --remove-app-root)
      REMOVE_APP_ROOT=1; shift ;;
    *)
      echo "[hermes-agent-runtime][error] unknown arg: $1" >&2
      exit 2
      ;;
  esac
done

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo "[hermes-agent-runtime][error] please run as root" >&2
  exit 1
fi

if [[ -f "${INSTALL_ROOT}/scripts/hermes-runtime-common.sh" ]]; then
  # shellcheck source=hermes-runtime-common.sh
  source "${INSTALL_ROOT}/scripts/hermes-runtime-common.sh"
  "${INSTALL_ROOT}/scripts/stop-runtime.sh" || true
  hermes_remove_edge_proxy_fragment || true
  HERMES_INSTALL_ROOT="${INSTALL_ROOT}" "${INSTALL_ROOT}/scripts/install-systemd.sh" uninstall || true
fi

if [[ "${REMOVE_APP_ROOT}" -eq 1 ]]; then
  case "${INSTALL_ROOT}" in
    /opt/nas-stack/apps/hermes-agent-runtime|/opt/nas-stack/apps/hermes-agent-runtime/*)
      rm -rf "${INSTALL_ROOT}" ;;
    *)
      echo "[hermes-agent-runtime][warn] skip unsafe cleanup target: ${INSTALL_ROOT}" >&2 ;;
  esac
fi

mkdir -p /var/lib/nas/app-installers/hermes-agent-runtime
cat >/var/lib/nas/app-installers/hermes-agent-runtime/install-state.json <<JSON
{
  "schema_version": 1,
  "component_id": "agent.hermes-runtime",
  "install_status": 0,
  "reason": 0,
  "phase": 0,
  "progress_percent": 100,
  "detail_code": 0,
  "updated_at": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")",
  "install_root": "${INSTALL_ROOT}"
}
JSON
echo "[hermes-agent-runtime] uninstalled"
