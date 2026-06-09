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
"${INSTALL_ROOT}/scripts/start-runtime.sh"
systemctl restart "${UNIT_NAME}"
echo "[jackett-runtime] systemd service installed"
