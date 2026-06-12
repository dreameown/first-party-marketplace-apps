#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEFAULTS="${ROOT}/config/install.defaults.json"
IMAGE_NAME="$(
  python3 - "${DEFAULTS}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["adapter_image"])
PY
)"

if [[ ! -s "${ROOT}/bin/jackett-adapter-linux-amd64" && ! -s "${ROOT}/bin/jackett-adapter-linux-arm64" ]]; then
  echo "[jackett-runtime][error] prebuilt adapter binaries are missing under ${ROOT}/bin" >&2
  exit 1
fi

docker build -f "${ROOT}/docker/Dockerfile.adapter" -t "${IMAGE_NAME}" "${ROOT}"
