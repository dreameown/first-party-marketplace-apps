#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SYSTEMD_DIR="${SYSTEMD_DIR:-/etc/systemd/system}"
INSTALL_ROOT="${SENSENOVA_U1_INSTALL_ROOT:-${ROOT}}"
START_RUNTIME=1

if [[ "${1:-}" == "uninstall" ]]; then
  systemctl disable --now nas-sensenova-u1-runtime.service 2>/dev/null || true
  rm -f "${SYSTEMD_DIR}/nas-sensenova-u1-runtime.service"
  systemctl daemon-reload
  echo "[sensenova-u1] systemd service removed"
  exit 0
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-start)
      START_RUNTIME=0
      shift
      ;;
    *)
      echo "[sensenova-u1][error] unknown arg: $1" >&2
      exit 2
      ;;
  esac
done

tmp="$(mktemp)"
trap 'rm -f "${tmp}"' EXIT
sed -e "s|/opt/nas-sensenova-u1-runtime|${INSTALL_ROOT}|g" \
  "${ROOT}/deploy/systemd/nas-sensenova-u1-runtime.service" >"${tmp}"
install -m 0644 "${tmp}" "${SYSTEMD_DIR}/nas-sensenova-u1-runtime.service"
systemctl daemon-reload
systemctl enable nas-sensenova-u1-runtime.service
if [[ "${START_RUNTIME}" -eq 0 ]]; then
  echo "[sensenova-u1] systemd service installed without runtime start"
  exit 0
fi
set +e
"${INSTALL_ROOT}/scripts/start-runtime.sh"
rv=$?
set -e
if [[ "${rv}" -eq 20 ]]; then
  exit 20
fi
if [[ "${rv}" -ne 0 ]]; then
  exit "${rv}"
fi
systemctl reset-failed nas-sensenova-u1-runtime.service 2>/dev/null || true
systemctl start nas-sensenova-u1-runtime.service
systemctl status nas-sensenova-u1-runtime.service --no-pager || true
echo "[sensenova-u1] systemd service installed"
