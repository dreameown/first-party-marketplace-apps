#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEFAULTS="$ROOT/config/install.defaults.json"
"$ROOT/scripts/stop-runtime.sh" || true
python3 - "$DEFAULTS" <<'PY'
import json
import sys
from pathlib import Path

defaults = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
fragment = Path(defaults["edge_proxy_fragment_path"])
try:
    fragment.unlink()
except FileNotFoundError:
    pass
PY
systemctl disable --now nas-smart-home-runtime.service || true
rm -f /etc/systemd/system/nas-smart-home-runtime.service
systemctl daemon-reload
