#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="${ROOT}/manifests/app-store.json"
INSTALLER_PACKAGE_URL=""

usage() {
  cat <<USAGE
usage: $0 [--installer-package-url <https-url>]

Options:
  --installer-package-url <https-url>  URL clients will use to download this package.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --installer-package-url)
      INSTALLER_PACKAGE_URL="${2:-}"; shift 2 ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "[whisperx-subtitle-package][error] unknown arg: $1" >&2
      usage
      exit 2
      ;;
  esac
done

VERSION="$(python3 - "${MANIFEST}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(str(json.load(handle)["version"]).strip())
PY
)"

python3 - "${ROOT}" <<'PY'
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
manifest = json.loads((root / "manifests" / "app-store.json").read_text(encoding="utf-8"))
agent = json.loads((root / "manifests" / "agent-capabilities.json").read_text(encoding="utf-8"))
requirements = (root / "python-requirements.lock").read_text(encoding="utf-8")
dockerfile = (root / "Dockerfile").read_text(encoding="utf-8")
runtime_config = json.loads((root / "config" / "runtime.example.json").read_text(encoding="utf-8"))

version = str(manifest.get("version") or "").strip()
image = str(manifest.get("dockerImage") or "").strip()
if not version:
    raise SystemExit("app version is required")
if not image.endswith(":" + version):
    raise SystemExit("dockerImage tag must match app version")
if manifest.get("installMode") != 1:
    raise SystemExit("first version must use generic Docker installMode=1")
if len(manifest.get("bundleComponents") or []) != 1:
    raise SystemExit("runtime must declare exactly one bundle component")
component = manifest["bundleComponents"][0]
if component.get("id") != "ai.whisperx-subtitle":
    raise SystemExit("component id must be ai.whisperx-subtitle")
if component.get("dockerImage") != image:
    raise SystemExit("bundle component image must match top-level dockerImage")
if component.get("hostAccessMode") != 0:
    raise SystemExit("subtitle runtime must not request host access")
volumes = set(component.get("volumes") or [])
required_volumes = {
    "state:/state",
    "workspace:/workspace",
    "models:/models",
}
if not required_volumes.issubset(volumes):
    raise SystemExit("subtitle runtime must keep state, workspace, and models under app-owned private paths")
if sorted(item["id"] for item in manifest.get("agentCapabilities") or []) != sorted(item["id"] for item in agent.get("agentCapabilities") or []):
    raise SystemExit("agent-capabilities.json must mirror app-store capability ids")
for package in ("faster-whisper==", "whisperx==", "torch==", "torchaudio=="):
    if package not in requirements:
        raise SystemExit(f"python-requirements.lock must pin {package.rstrip('=')}")
if "ffmpeg \\" in dockerfile or " ffmpeg" in dockerfile:
    raise SystemExit("Dockerfile must not install a container-local ffmpeg; runtime must use the system Jellyfin ffmpeg mount")
if runtime_config.get("ffmpeg_bin") != "/usr/lib/jellyfin-ffmpeg/ffmpeg":
    raise SystemExit("runtime config must declare the system Jellyfin ffmpeg binary path")
if "WHISPERX_FFMPEG_BIN" not in dockerfile:
    raise SystemExit("Dockerfile must declare the ffmpeg binary contract")
if "runtime.server" not in dockerfile:
    raise SystemExit("Dockerfile must start the runtime server")
PY

python3 -m py_compile "${ROOT}/runtime/server.py"

DIST_DIR="${ROOT}/dist"
PACKAGE_NAME="whisperx-subtitle-runtime_${VERSION}.tar.gz"
PACKAGED_MANIFEST="${DIST_DIR}/app-store.packaged.json"
STAGING_DIR="${DIST_DIR}/package-staging"
mkdir -p "${DIST_DIR}"
rm -rf "${STAGING_DIR}"
rm -f "${DIST_DIR}/${PACKAGE_NAME}" "${DIST_DIR}/${PACKAGE_NAME}.sha256" "${PACKAGED_MANIFEST}"
mkdir -p "${STAGING_DIR}"

COPYFILE_DISABLE=1 tar \
  --no-xattrs \
  --exclude="./dist" \
  --exclude="./.DS_Store" \
  --exclude="._*" \
  --exclude="./runtime/__pycache__" \
  -C "${ROOT}" \
  -cf - \
  . | tar --no-xattrs -C "${STAGING_DIR}" -xf -

COPYFILE_DISABLE=1 tar \
  --no-xattrs \
  --exclude="./.DS_Store" \
  --exclude="._*" \
  -C "${STAGING_DIR}" \
  -czf "${DIST_DIR}/${PACKAGE_NAME}" \
  .

sha256sum "${DIST_DIR}/${PACKAGE_NAME}" >"${DIST_DIR}/${PACKAGE_NAME}.sha256"
SHA256="$(awk '{print $1}' "${DIST_DIR}/${PACKAGE_NAME}.sha256")"

python3 - "${MANIFEST}" "${PACKAGED_MANIFEST}" "${INSTALLER_PACKAGE_URL}" "${SHA256}" <<'PY'
import json
import sys

manifest_path, output_path, package_url, sha256 = sys.argv[1:5]
with open(manifest_path, "r", encoding="utf-8") as handle:
    manifest = json.load(handle)

artifacts = []
has_package = False
for artifact in manifest.get("artifacts") or []:
    item = dict(artifact)
    if item.get("type") == "installer_package":
        has_package = True
        item["sha256"] = sha256
        if package_url:
            item["url"] = package_url
    artifacts.append(item)
if package_url and not has_package:
    artifacts.insert(0, {
        "id": "installer-package",
        "type": "installer_package",
        "componentId": "ai.whisperx-subtitle",
        "platform": "linux",
        "url": package_url,
        "sha256": sha256,
        "required": True,
        "metadata": {
            "version": manifest.get("version"),
            "archiveType": 1
        }
    })
manifest["artifacts"] = artifacts

with open(output_path, "w", encoding="utf-8") as handle:
    json.dump(manifest, handle, indent=2, ensure_ascii=False)
    handle.write("\n")
PY

echo "${DIST_DIR}/${PACKAGE_NAME}"
echo "${PACKAGED_MANIFEST}"
