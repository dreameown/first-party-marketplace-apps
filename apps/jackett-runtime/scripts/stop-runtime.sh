#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEFAULTS="${ROOT}/config/install.defaults.json"
STATE_ROOT="$(
  python3 - "${DEFAULTS}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["state_root"])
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
LAYOUT="${STATE_ROOT}/layout.json"

write_staged_state() {
  mkdir -p "${INSTALLER_STATE_DIR}"
  python3 - "${INSTALLER_STATE_DIR}/install-state.json" "${ROOT}" "${DEFAULTS}" <<'PY'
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
}

if [[ ! -f "${LAYOUT}" ]]; then
  echo "[jackett-runtime] layout missing; nothing to stop"
  write_staged_state
  exit 0
fi

COMPOSE_FILE="$(
  python3 - "${LAYOUT}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["compose_output_path"])
PY
)"
PROJECT_NAME="$(
  python3 - "${LAYOUT}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["compose_project_name"])
PY
)"

docker compose -p "${PROJECT_NAME}" -f "${COMPOSE_FILE}" down --remove-orphans
EDGE_PROXY="$(
  python3 - "${DEFAULTS}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["edge_proxy_fragment_path"])
PY
)"
rm -f "${EDGE_PROXY}"
write_staged_state
echo "[jackett-runtime] stopped"
