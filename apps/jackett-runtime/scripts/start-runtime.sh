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

write_running_state() {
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
    "install_status": 5,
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

PRESERVE_API_KEY=()
if [[ "${1:-}" == "--preserve-api-key" ]]; then
  PRESERVE_API_KEY=(--preserve-api-key)
fi
python3 "${ROOT}/scripts/write_runtime_layout.py" "${DEFAULTS}" "${PRESERVE_API_KEY[@]}"
python3 "${ROOT}/scripts/render_compose.py" "${LAYOUT}"
python3 "${ROOT}/scripts/write_edge_proxy.py" "${DEFAULTS}"

source "${ROOT}/scripts/nas-docker-registry-auth.sh"
JACKETT_IMAGE="$(
  python3 - "${LAYOUT}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["jackett_image"])
PY
)"
nas_docker_registry_login \
  "${NAS_JACKETT_REGISTRY_HOST:-di.nexusgen.net}" \
  "${JACKETT_IMAGE}" \
  "NAS_JACKETT"
python3 "${ROOT}/scripts/prepare-runtime-images.py" "${ROOT}" "${LAYOUT}"

ADAPTER_IMAGE="$(
  python3 - "${LAYOUT}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["adapter_image"])
PY
)"
adapter_image_matches_package() {
  python3 - "${DEFAULTS}" "${ADAPTER_IMAGE}" "${ROOT}" <<'PY'
import hashlib
import json
import subprocess
import sys
from pathlib import Path

defaults_path, image, root_path = sys.argv[1:4]
with open(defaults_path, "r", encoding="utf-8") as handle:
    defaults = json.load(handle)

arch_result = subprocess.run(
    ["docker", "info", "--format", "{{.Architecture}}"],
    check=True,
    text=True,
    stdout=subprocess.PIPE,
)
arch = arch_result.stdout.strip()
arch = {"x86_64": "amd64", "aarch64": "arm64"}.get(arch, arch)
binary = Path(root_path) / "bin" / f"jackett-adapter-linux-{arch}"
if not binary.is_file():
    raise SystemExit(1)
digest = hashlib.sha256(binary.read_bytes()).hexdigest()

inspect = subprocess.run(
    ["docker", "image", "inspect", image],
    text=True,
    stdout=subprocess.PIPE,
    stderr=subprocess.DEVNULL,
    check=False,
)
if inspect.returncode != 0:
    raise SystemExit(1)
payload = json.loads(inspect.stdout or "[]")
labels = (((payload or [{}])[0].get("Config") or {}).get("Labels") or {})
if labels.get("org.nas.image.version") != str(defaults["package_version"]):
    raise SystemExit(1)
if labels.get("org.nas.image.binary_sha256") != digest:
    raise SystemExit(1)
PY
}
if ! adapter_image_matches_package; then
  docker pull "${ADAPTER_IMAGE}" >/dev/null 2>&1 || true
fi
if ! adapter_image_matches_package; then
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

docker compose -p "${PROJECT_NAME}" -f "${COMPOSE_FILE}" up -d --remove-orphans --force-recreate jackett jackett-adapter
write_running_state
echo "[jackett-runtime] started"
