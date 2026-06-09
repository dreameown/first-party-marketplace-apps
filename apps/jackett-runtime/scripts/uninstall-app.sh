#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEFAULTS="${ROOT}/config/install.defaults.json"
INSTALL_ROOT="$(
  python3 - "${DEFAULTS}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["install_root"])
PY
)"

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo "[jackett-runtime][error] run as root" >&2
  exit 1
fi

if [[ -x "${INSTALL_ROOT}/scripts/stop-runtime.sh" ]]; then
  "${INSTALL_ROOT}/scripts/stop-runtime.sh"
fi
"${ROOT}/scripts/install-systemd.sh" uninstall
rm -rf "${INSTALL_ROOT}"
echo "[jackett-runtime] uninstalled"
