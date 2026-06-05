#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=hermes-runtime-common.sh
source "${ROOT}/scripts/hermes-runtime-common.sh"

DIST_DIR="${ROOT}/dist"
PACKAGE_NAME="hermes-agent-runtime_${HERMES_PACKAGE_VERSION}.tar.gz"
mkdir -p "${DIST_DIR}"
rm -f "${DIST_DIR}/${PACKAGE_NAME}" "${DIST_DIR}/${PACKAGE_NAME}.sha256"

COPYFILE_DISABLE=1 tar \
  --exclude="./dist" \
  --exclude="./.DS_Store" \
  --exclude="._*" \
  --exclude="*/__pycache__" \
  --exclude="*.pyc" \
  -C "${ROOT}" \
  -czf "${DIST_DIR}/${PACKAGE_NAME}" \
  .

sha256sum "${DIST_DIR}/${PACKAGE_NAME}" >"${DIST_DIR}/${PACKAGE_NAME}.sha256"
echo "${DIST_DIR}/${PACKAGE_NAME}"
