#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/stop-runtime.sh" || true
systemctl disable --now nas-smart-home-runtime.service || true
rm -f /etc/systemd/system/nas-smart-home-runtime.service
systemctl daemon-reload
