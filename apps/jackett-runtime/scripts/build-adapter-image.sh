#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(dirname "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "${SCRIPT_DIR}" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DEFAULTS="${ROOT}/config/install.defaults.json"
read -r IMAGE_NAME APP_VERSION < <(
  python3 - "${DEFAULTS}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    data = json.load(handle)
print(data["adapter_image"], data["package_version"])
PY
)

DOCKER_ARCH="$(docker info --format '{{.Architecture}}')"
case "${DOCKER_ARCH}" in
  x86_64) TARGETARCH="amd64" ;;
  aarch64) TARGETARCH="arm64" ;;
  *) TARGETARCH="${DOCKER_ARCH}" ;;
esac
ADAPTER_BINARY="${ROOT}/bin/jackett-adapter-linux-${TARGETARCH}"

if [[ ! -s "${ADAPTER_BINARY}" ]]; then
  echo "[jackett-runtime][error] prebuilt adapter binary is missing: ${ADAPTER_BINARY}" >&2
  exit 1
fi

ADAPTER_BINARY_SHA256="$(sha256sum "${ADAPTER_BINARY}" | awk '{print $1}')"

docker build \
  --build-arg "TARGETARCH=${TARGETARCH}" \
  --build-arg "APP_VERSION=${APP_VERSION}" \
  --build-arg "ADAPTER_BINARY_SHA256=${ADAPTER_BINARY_SHA256}" \
  -f "${ROOT}/docker/Dockerfile.adapter" \
  -t "${IMAGE_NAME}" \
  "${ROOT}"
