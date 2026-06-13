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

PRESERVE_API_KEY=()
if [[ "${1:-}" == "--preserve-api-key" ]]; then
  PRESERVE_API_KEY=(--preserve-api-key)
fi
python3 "${ROOT}/scripts/write_runtime_layout.py" "${DEFAULTS}" "${PRESERVE_API_KEY[@]}"
python3 "${ROOT}/scripts/render_compose.py" "${LAYOUT}"
python3 "${ROOT}/scripts/write_edge_proxy.py" "${DEFAULTS}"

docker_registry_login() {
  local registry="${NAS_JACKETT_REGISTRY_HOST:-101.47.73.96:80}"
  local username="${NAS_JACKETT_REGISTRY_USERNAME:-robot$nas_pull}"
  local password="${NAS_JACKETT_REGISTRY_PASSWORD:-Mibbdi4aGaJhBN9qvcCpMBmuiK4FADRp}"
  [[ -n "${registry}" && -n "${username}" && -n "${password}" ]] || return 0
  if docker manifest inspect --insecure "${registry}/lscr/linuxserver/jackett:latest" >/dev/null 2>&1; then
    return 0
  fi
  printf '%s\n' "${password}" | docker login "${registry}" -u "${username}" --password-stdin >/dev/null
}

docker_registry_login
python3 "${ROOT}/scripts/prepare-runtime-images.py" "${ROOT}" "${LAYOUT}"

ADAPTER_IMAGE="$(
  python3 - "${LAYOUT}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["adapter_image"])
PY
)"
if ! docker image inspect "${ADAPTER_IMAGE}" >/dev/null 2>&1; then
  "${ROOT}/scripts/build-adapter-image.sh"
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

docker compose -p "${PROJECT_NAME}" -f "${COMPOSE_FILE}" up -d --remove-orphans
echo "[jackett-runtime] started"
