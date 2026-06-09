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

docker build -f "${ROOT}/docker/Dockerfile.adapter" -t "${IMAGE_NAME}" "${ROOT}"
