#!/usr/bin/env bash
set -euo pipefail

SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
SOURCE_ROOT="$(cd "${SELF_DIR}/.." && pwd)"
DEFAULTS="${SOURCE_ROOT}/config/install.defaults.json"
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

rm -rf "${INSTALL_ROOT}"
mkdir -p "${INSTALL_ROOT}"
cp -R "${SOURCE_ROOT}/." "${INSTALL_ROOT}/"
chmod +x \
  "${INSTALL_ROOT}/scripts/"*.sh \
  "${INSTALL_ROOT}/scripts/"*.py

"${INSTALL_ROOT}/scripts/install-systemd.sh"
"${INSTALL_ROOT}/scripts/start-runtime.sh" --preserve-api-key
echo "[jackett-runtime] installed at ${INSTALL_ROOT}"
