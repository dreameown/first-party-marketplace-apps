#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=hermes-runtime-common.sh
source "${ROOT}/scripts/hermes-runtime-common.sh"

DIST_DIR="${ROOT}/dist"
PACKAGE_NAME="hermes-agent-runtime_${HERMES_PACKAGE_VERSION}.tar.gz"
PACKAGED_MANIFEST="${DIST_DIR}/app-store.packaged.json"
mkdir -p "${DIST_DIR}"
rm -f "${DIST_DIR}/${PACKAGE_NAME}" "${DIST_DIR}/${PACKAGE_NAME}.sha256" "${PACKAGED_MANIFEST}"

COPYFILE_DISABLE=1 tar \
  --no-xattrs \
  --exclude="./dist" \
  --exclude="./.DS_Store" \
  --exclude="._*" \
  --exclude="*/__pycache__" \
  --exclude="*.pyc" \
  -C "${ROOT}" \
  -czf "${DIST_DIR}/${PACKAGE_NAME}" \
  .

sha256sum "${DIST_DIR}/${PACKAGE_NAME}" >"${DIST_DIR}/${PACKAGE_NAME}.sha256"
SHA256="$(awk '{print $1}' "${DIST_DIR}/${PACKAGE_NAME}.sha256")"

python3 - "${ROOT}/manifests/app-store.json" "${PACKAGED_MANIFEST}" "${SHA256}" <<'PY'
import json
import sys

manifest_path, output_path, sha256 = sys.argv[1:4]
with open(manifest_path, "r", encoding="utf-8") as handle:
    manifest = json.load(handle)

component = dict(manifest.get("component") or {})
component["installerPackageSha256"] = sha256
manifest["component"] = component

artifacts = []
for artifact in manifest.get("artifacts") or []:
    item = dict(artifact)
    if item.get("type") == "installer_package":
        item["sha256"] = sha256
    artifacts.append(item)
manifest["artifacts"] = artifacts

with open(output_path, "w", encoding="utf-8") as handle:
    json.dump(manifest, handle, indent=2, ensure_ascii=False)
    handle.write("\n")
PY

echo "${DIST_DIR}/${PACKAGE_NAME}"
echo "${PACKAGED_MANIFEST}"
