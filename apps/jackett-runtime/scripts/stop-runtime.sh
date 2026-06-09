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
LAYOUT="${STATE_ROOT}/layout.json"

if [[ ! -f "${LAYOUT}" ]]; then
  echo "[jackett-runtime] layout missing; nothing to stop"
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
echo "[jackett-runtime] stopped"
