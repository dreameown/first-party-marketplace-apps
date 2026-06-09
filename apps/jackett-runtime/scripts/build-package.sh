#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="${ROOT}/manifests/app-store.json"

VERSION="$(python3 - "${MANIFEST}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(str(json.load(handle)["version"]).strip())
PY
)"

DIST_DIR="${ROOT}/dist"
PACKAGE_NAME="jackett-runtime_${VERSION}.tar.gz"
mkdir -p "${DIST_DIR}"
rm -f "${DIST_DIR}/${PACKAGE_NAME}" "${DIST_DIR}/${PACKAGE_NAME}.sha256"

COPYFILE_DISABLE=1 tar \
  --exclude="./dist" \
  --exclude="./.DS_Store" \
  --exclude="._*" \
  -C "${ROOT}" \
  -czf "${DIST_DIR}/${PACKAGE_NAME}" \
  .

sha256sum "${DIST_DIR}/${PACKAGE_NAME}" >"${DIST_DIR}/${PACKAGE_NAME}.sha256"
echo "${DIST_DIR}/${PACKAGE_NAME}"
