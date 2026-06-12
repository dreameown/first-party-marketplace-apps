#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEFAULTS="${ROOT}/config/install.defaults.json"
SYSTEMD_DIR="/etc/systemd/system"
INSTALL_ROOT="$(
  python3 - "${DEFAULTS}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["install_root"])
PY
)"
INSTALLER_STATE_DIR="$(
  python3 - "${DEFAULTS}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["installer_state_dir"])
PY
)"
UNIT_NAME="$(
  python3 - "${DEFAULTS}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["systemd_unit_name"])
PY
)"

if [[ "${1:-}" == "uninstall" ]]; then
  systemctl disable --now "${UNIT_NAME}" 2>/dev/null || true
  rm -f "${SYSTEMD_DIR}/${UNIT_NAME}"
  systemctl daemon-reload
  echo "[jackett-runtime] systemd service removed"
  exit 0
fi

tmp="$(mktemp)"
trap 'rm -f "${tmp}"' EXIT
sed "s|/opt/nas-stack/apps/jackett-runtime|${INSTALL_ROOT}|g" \
  "${ROOT}/deploy/systemd/nas-jackett-runtime.service" >"${tmp}"
install -m 0644 "${tmp}" "${SYSTEMD_DIR}/${UNIT_NAME}"
systemctl daemon-reload
systemctl enable "${UNIT_NAME}"
systemctl reset-failed "${UNIT_NAME}" 2>/dev/null || true
mkdir -p "${INSTALLER_STATE_DIR}"
python3 - "${INSTALLER_STATE_DIR}/install-state.json" "${INSTALL_ROOT}" "${DEFAULTS}" <<'PY'
import json
import sys
from datetime import datetime, timezone

state_path, install_root, defaults_path = sys.argv[1:4]
with open(defaults_path, "r", encoding="utf-8") as handle:
    defaults = json.load(handle)
payload = {
    "schema_version": 1,
    "component_id": defaults["edge_proxy_service_key"],
    "package_version": defaults["package_version"],
    "install_status": 2,
    "reason": 0,
    "phase": 8,
    "progress_percent": 100,
    "detail_code": 0,
    "updated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "install_root": install_root,
}
with open(state_path, "w", encoding="utf-8") as handle:
    json.dump(payload, handle, indent=2)
    handle.write("\n")
PY
echo "[jackett-runtime] systemd service installed"
