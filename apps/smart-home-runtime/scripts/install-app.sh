#!/usr/bin/env bash
set -euo pipefail
[[ "${EUID:-$(id -u)}" -eq 0 ]] || { echo 'run as root' >&2; exit 1; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INSTALL_ROOT="$(python3 -c 'import json; print(json.load(open("'$ROOT'/config/install.defaults.json"))["install_root"])')"
rm -rf "$INSTALL_ROOT"
mkdir -p "$INSTALL_ROOT"
cp -R "$ROOT/." "$INSTALL_ROOT/"
chmod +x "$INSTALL_ROOT/scripts/"*.sh "$INSTALL_ROOT/scripts/"*.py
"$INSTALL_ROOT/scripts/install-systemd.sh"
"$INSTALL_ROOT/scripts/start-runtime.sh"
